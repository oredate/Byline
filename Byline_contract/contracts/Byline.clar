;; Byline - Journalism Attribution Protocol
;; Article ownership, syndication rights, and contributor credit
;; that survives content aggregation.

;; ============================================================
;; CONSTANTS
;; ============================================================

(define-constant CONTRACT-OWNER tx-sender)

(define-constant ERR-NOT-AUTHORIZED         (err u100))
(define-constant ERR-ARTICLE-NOT-FOUND      (err u101))
(define-constant ERR-ALREADY-REGISTERED     (err u102))
(define-constant ERR-INVALID-PARAMS         (err u103))
(define-constant ERR-CONTRIBUTOR-NOT-FOUND  (err u104))
(define-constant ERR-SYNDICATION-NOT-FOUND  (err u105))
(define-constant ERR-ALREADY-SYNDICATED     (err u106))
(define-constant ERR-LICENSE-EXPIRED        (err u107))
(define-constant ERR-SELF-SYNDICATION       (err u108))
(define-constant ERR-SHARE-OVERFLOW         (err u109))
(define-constant ERR-NOT-PENDING            (err u110))
(define-constant ERR-ALREADY-CONTRIBUTOR    (err u111))
(define-constant ERR-RETRACTION-EXISTS      (err u112))
(define-constant ERR-ARTICLE-RETRACTED      (err u113))

;; License types (stored as uint)
;; 1 = All Rights Reserved
;; 2 = CC-BY (attribution required)
;; 3 = CC-BY-SA (share-alike)
;; 4 = CC-BY-NC (non-commercial)
;; 5 = Public Domain
(define-constant LICENSE-ALL-RIGHTS-RESERVED u1)
(define-constant LICENSE-CC-BY               u2)
(define-constant LICENSE-CC-BY-SA            u3)
(define-constant LICENSE-CC-BY-NC            u4)
(define-constant LICENSE-PUBLIC-DOMAIN       u5)

;; Syndication status
(define-constant SYNDICATION-PENDING  u1)
(define-constant SYNDICATION-ACTIVE   u2)
(define-constant SYNDICATION-REVOKED  u3)
(define-constant SYNDICATION-EXPIRED  u4)

;; Maximum contributors per article
(define-constant MAX-CONTRIBUTORS u10)

;; Basis points denominator (100.00%)
(define-constant BASIS-POINTS u10000)

;; ============================================================
;; DATA MAPS AND VARS
;; ============================================================

;; Auto-incrementing article ID counter
(define-data-var next-article-id uint u1)

;; Auto-incrementing syndication request ID counter
(define-data-var next-syndication-id uint u1)

;; Core article record
(define-map articles
  { article-id: uint }
  {
    owner:             principal,          ;; current rights holder
    original-author:   principal,          ;; immutable original author
    content-hash:      (string-ascii 64),  ;; SHA-256 hex of the canonical content
    title:             (string-ascii 200),
    publication:       (string-ascii 100), ;; outlet name
    published-at:      uint,               ;; stacks block height of publication
    license-type:      uint,
    license-expiry:    uint,               ;; block height; 0 = perpetual
    is-retracted:      bool,
    retraction-note:   (string-ascii 200),
    contributor-count: uint
  }
)

;; content-hash -> article-id index (prevents duplicate registrations)
(define-map hash-to-article
  { content-hash: (string-ascii 64) }
  { article-id: uint }
)

;; Per-article contributor list
;; contributor-index is 0-based up to (MAX-CONTRIBUTORS - 1)
(define-map contributors
  { article-id: uint, contributor-index: uint }
  {
    contributor:  principal,
    role:         (string-ascii 50),  ;; e.g. "author", "editor", "photographer"
    credit-share: uint,               ;; basis points of revenue share (0-10000)
    added-at:     uint                ;; block height
  }
)

;; Reverse index: is a principal already a contributor on a given article?
(define-map contributor-exists
  { article-id: uint, contributor: principal }
  { contributor-index: uint }
)

;; Syndication requests and grants
(define-map syndications
  { syndication-id: uint }
  {
    article-id:   uint,
    requester:    principal,   ;; outlet requesting syndication rights
    granted-by:   principal,   ;; owner who granted (or CONTRACT-OWNER for pending)
    status:       uint,        ;; SYNDICATION-* constants
    terms-note:   (string-ascii 200),
    requested-at: uint,
    responded-at: uint,        ;; 0 if still pending
    expires-at:   uint         ;; block height; 0 = perpetual once active
  }
)

;; Index: article-id + requester -> syndication-id
(define-map article-syndication-index
  { article-id: uint, requester: principal }
  { syndication-id: uint }
)

;; Transfer history for provenance
(define-map transfer-history
  { article-id: uint, transfer-index: uint }
  {
    from:           principal,
    to:             principal,
    transferred-at: uint
  }
)

(define-map transfer-count
  { article-id: uint }
  { count: uint }
)

;; ============================================================
;; PRIVATE HELPERS
;; ============================================================

(define-private (is-article-owner (article-id uint) (caller principal))
  (match (map-get? articles { article-id: article-id })
    article (is-eq (get owner article) caller)
    false
  )
)

(define-private (valid-license (license-type uint))
  (and (>= license-type u1) (<= license-type u5))
)

(define-private (get-next-article-id)
  (let ((current (var-get next-article-id)))
    (var-set next-article-id (+ current u1))
    current
  )
)

(define-private (get-next-syndication-id)
  (let ((current (var-get next-syndication-id)))
    (var-set next-syndication-id (+ current u1))
    current
  )
)

;; Check whether a syndication license is currently valid
(define-private (syndication-is-valid (syndication-id uint))
  (match (map-get? syndications { syndication-id: syndication-id })
    syn
      (and
        (is-eq (get status syn) SYNDICATION-ACTIVE)
        (or
          (is-eq (get expires-at syn) u0)
          (< stacks-block-height (get expires-at syn))
        )
      )
    false
  )
)

;; ============================================================
;; PUBLIC FUNCTIONS
;; ============================================================

;; -- Article Registration -----------------------------------

;; Register a new article on-chain.
;; content-hash  : SHA-256 hex digest of the canonical article text
;; license-expiry: 0 for perpetual, otherwise a future block height
(define-public (register-article
    (content-hash   (string-ascii 64))
    (title          (string-ascii 200))
    (publication    (string-ascii 100))
    (license-type   uint)
    (license-expiry uint)
  )
  (let
    (
      (caller     tx-sender)
      (article-id (get-next-article-id))
    )
    ;; Validate inputs
    (asserts! (not (is-eq content-hash "")) ERR-INVALID-PARAMS)
    (asserts! (not (is-eq title ""))        ERR-INVALID-PARAMS)
    (asserts! (valid-license license-type)  ERR-INVALID-PARAMS)
    (asserts!
      (or (is-eq license-expiry u0) (> license-expiry stacks-block-height))
      ERR-INVALID-PARAMS
    )
    ;; Prevent duplicate content-hash registrations
    (asserts!
      (is-none (map-get? hash-to-article { content-hash: content-hash }))
      ERR-ALREADY-REGISTERED
    )
    ;; Store article
    (map-set articles { article-id: article-id }
      {
        owner:             caller,
        original-author:   caller,
        content-hash:      content-hash,
        title:             title,
        publication:       publication,
        published-at:      stacks-block-height,
        license-type:      license-type,
        license-expiry:    license-expiry,
        is-retracted:      false,
        retraction-note:   "",
        contributor-count: u0
      }
    )
    ;; Store hash index
    (map-set hash-to-article { content-hash: content-hash }
      { article-id: article-id }
    )
    ;; Register original author as first contributor (role: author, 100% share)
    (map-set contributors { article-id: article-id, contributor-index: u0 }
      {
        contributor:  caller,
        role:         "author",
        credit-share: BASIS-POINTS,
        added-at:     stacks-block-height
      }
    )
    (map-set contributor-exists { article-id: article-id, contributor: caller }
      { contributor-index: u0 }
    )
    ;; Update contributor count to 1
    (map-set articles { article-id: article-id }
      (merge
        (unwrap-panic (map-get? articles { article-id: article-id }))
        { contributor-count: u1 }
      )
    )
    (ok article-id)
  )
)

;; -- Contributor Management ---------------------------------

;; Add a named contributor (editor, photographer, etc.) to an article.
;; credit-share is in basis points. The owner manages how shares are
;; distributed; the contract does not enforce they sum to 10000.
(define-public (add-contributor
    (article-id   uint)
    (contributor  principal)
    (role         (string-ascii 50))
    (credit-share uint)
  )
  (let
    (
      (caller  tx-sender)
      (article (unwrap! (map-get? articles { article-id: article-id }) ERR-ARTICLE-NOT-FOUND))
    )
    (asserts! (is-eq (get owner article) caller) ERR-NOT-AUTHORIZED)
    (asserts! (not (get is-retracted article))   ERR-ARTICLE-RETRACTED)
    (asserts! (not (is-eq contributor caller))   ERR-INVALID-PARAMS)
    (asserts! (<= credit-share BASIS-POINTS)      ERR-SHARE-OVERFLOW)
    (asserts! (not (is-eq role ""))              ERR-INVALID-PARAMS)
    ;; Enforce contributor cap
    (asserts! (< (get contributor-count article) MAX-CONTRIBUTORS) ERR-INVALID-PARAMS)
    ;; Prevent duplicate contributor entries
    (asserts!
      (is-none (map-get? contributor-exists { article-id: article-id, contributor: contributor }))
      ERR-ALREADY-CONTRIBUTOR
    )
    (let ((new-index (get contributor-count article)))
      (map-set contributors { article-id: article-id, contributor-index: new-index }
        {
          contributor:  contributor,
          role:         role,
          credit-share: credit-share,
          added-at:     stacks-block-height
        }
      )
      (map-set contributor-exists { article-id: article-id, contributor: contributor }
        { contributor-index: new-index }
      )
      (map-set articles { article-id: article-id }
        (merge article { contributor-count: (+ new-index u1) })
      )
      (ok new-index)
    )
  )
)

;; Update the credit-share of an existing contributor.
(define-public (update-contributor-share
    (article-id  uint)
    (contributor principal)
    (new-share   uint)
  )
  (let
    (
      (caller      tx-sender)
      (article     (unwrap! (map-get? articles { article-id: article-id }) ERR-ARTICLE-NOT-FOUND))
      (contrib-ref (unwrap! (map-get? contributor-exists { article-id: article-id, contributor: contributor }) ERR-CONTRIBUTOR-NOT-FOUND))
      (contrib-idx (get contributor-index contrib-ref))
      (contrib     (unwrap! (map-get? contributors { article-id: article-id, contributor-index: contrib-idx }) ERR-CONTRIBUTOR-NOT-FOUND))
    )
    (asserts! (is-eq (get owner article) caller) ERR-NOT-AUTHORIZED)
    (asserts! (not (get is-retracted article))   ERR-ARTICLE-RETRACTED)
    (asserts! (<= new-share BASIS-POINTS)         ERR-SHARE-OVERFLOW)
    (map-set contributors { article-id: article-id, contributor-index: contrib-idx }
      (merge contrib { credit-share: new-share })
    )
    (ok true)
  )
)

;; -- Ownership Transfer -------------------------------------

;; Transfer article ownership (e.g. to a new publisher or rights holder).
;; Full provenance is recorded on every transfer.
(define-public (transfer-ownership
    (article-id uint)
    (new-owner  principal)
  )
  (let
    (
      (caller     tx-sender)
      (article    (unwrap! (map-get? articles { article-id: article-id }) ERR-ARTICLE-NOT-FOUND))
      (xfer-count (default-to { count: u0 }
                    (map-get? transfer-count { article-id: article-id })))
    )
    (asserts! (is-eq (get owner article) caller) ERR-NOT-AUTHORIZED)
    (asserts! (not (get is-retracted article))   ERR-ARTICLE-RETRACTED)
    (asserts! (not (is-eq new-owner caller))     ERR-INVALID-PARAMS)
    ;; Record provenance entry
    (map-set transfer-history
      { article-id: article-id, transfer-index: (get count xfer-count) }
      {
        from:           caller,
        to:             new-owner,
        transferred-at: stacks-block-height
      }
    )
    (map-set transfer-count { article-id: article-id }
      { count: (+ (get count xfer-count) u1) }
    )
    ;; Update owner field
    (map-set articles { article-id: article-id }
      (merge article { owner: new-owner })
    )
    (ok true)
  )
)

;; -- License Updates ----------------------------------------

;; Owner may update the license type and/or expiry for an article.
(define-public (update-license
    (article-id     uint)
    (license-type   uint)
    (license-expiry uint)
  )
  (let
    (
      (caller  tx-sender)
      (article (unwrap! (map-get? articles { article-id: article-id }) ERR-ARTICLE-NOT-FOUND))
    )
    (asserts! (is-eq (get owner article) caller) ERR-NOT-AUTHORIZED)
    (asserts! (not (get is-retracted article))   ERR-ARTICLE-RETRACTED)
    (asserts! (valid-license license-type)       ERR-INVALID-PARAMS)
    (asserts!
      (or (is-eq license-expiry u0) (> license-expiry stacks-block-height))
      ERR-INVALID-PARAMS
    )
    (map-set articles { article-id: article-id }
      (merge article { license-type: license-type, license-expiry: license-expiry })
    )
    (ok true)
  )
)

;; -- Retraction ---------------------------------------------

;; Owner or original author may retract an article.
;; Retraction is permanent and cannot be reversed.
(define-public (retract-article
    (article-id      uint)
    (retraction-note (string-ascii 200))
  )
  (let
    (
      (caller  tx-sender)
      (article (unwrap! (map-get? articles { article-id: article-id }) ERR-ARTICLE-NOT-FOUND))
    )
    (asserts!
      (or
        (is-eq (get owner article) caller)
        (is-eq (get original-author article) caller)
      )
      ERR-NOT-AUTHORIZED
    )
    (asserts! (not (get is-retracted article)) ERR-RETRACTION-EXISTS)
    (map-set articles { article-id: article-id }
      (merge article { is-retracted: true, retraction-note: retraction-note })
    )
    (ok true)
  )
)

;; -- Syndication Rights ------------------------------------

;; Any principal (outlet) may request syndication rights for an article.
;; The article owner must explicitly approve before rights are active.
;; expires-at: desired expiry block height; pass u0 for perpetual.
(define-public (request-syndication
    (article-id uint)
    (terms-note (string-ascii 200))
    (expires-at uint)
  )
  (let
    (
      (caller         tx-sender)
      (article        (unwrap! (map-get? articles { article-id: article-id }) ERR-ARTICLE-NOT-FOUND))
      (syndication-id (get-next-syndication-id))
    )
    (asserts! (not (get is-retracted article)) ERR-ARTICLE-RETRACTED)
    ;; Owner cannot syndicate to themselves
    (asserts! (not (is-eq (get owner article) caller)) ERR-SELF-SYNDICATION)
    ;; One active/pending request per requester per article
    (asserts!
      (is-none (map-get? article-syndication-index { article-id: article-id, requester: caller }))
      ERR-ALREADY-SYNDICATED
    )
    (asserts!
      (or (is-eq expires-at u0) (> expires-at stacks-block-height))
      ERR-INVALID-PARAMS
    )
    (map-set syndications { syndication-id: syndication-id }
      {
        article-id:   article-id,
        requester:    caller,
        granted-by:   CONTRACT-OWNER,      ;; placeholder until owner responds
        status:       SYNDICATION-PENDING,
        terms-note:   terms-note,
        requested-at: stacks-block-height,
        responded-at: u0,
        expires-at:   expires-at
      }
    )
    (map-set article-syndication-index { article-id: article-id, requester: caller }
      { syndication-id: syndication-id }
    )
    (ok syndication-id)
  )
)

;; Article owner approves a pending syndication request.
(define-public (approve-syndication (syndication-id uint))
  (let
    (
      (caller  tx-sender)
      (syn     (unwrap! (map-get? syndications { syndication-id: syndication-id }) ERR-SYNDICATION-NOT-FOUND))
      (article (unwrap! (map-get? articles { article-id: (get article-id syn) }) ERR-ARTICLE-NOT-FOUND))
    )
    (asserts! (is-eq (get owner article) caller)       ERR-NOT-AUTHORIZED)
    (asserts! (not (get is-retracted article))         ERR-ARTICLE-RETRACTED)
    (asserts! (is-eq (get status syn) SYNDICATION-PENDING) ERR-NOT-PENDING)
    (map-set syndications { syndication-id: syndication-id }
      (merge syn
        {
          status:       SYNDICATION-ACTIVE,
          granted-by:   caller,
          responded-at: stacks-block-height
        }
      )
    )
    (ok true)
  )
)

;; Article owner rejects a pending syndication request.
;; The index entry is removed so the requester may submit a new request later.
(define-public (reject-syndication (syndication-id uint))
  (let
    (
      (caller  tx-sender)
      (syn     (unwrap! (map-get? syndications { syndication-id: syndication-id }) ERR-SYNDICATION-NOT-FOUND))
      (article (unwrap! (map-get? articles { article-id: (get article-id syn) }) ERR-ARTICLE-NOT-FOUND))
    )
    (asserts! (is-eq (get owner article) caller)       ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status syn) SYNDICATION-PENDING) ERR-NOT-PENDING)
    ;; Clear index so requester can try again
    (map-delete article-syndication-index
      { article-id: (get article-id syn), requester: (get requester syn) }
    )
    (map-set syndications { syndication-id: syndication-id }
      (merge syn
        {
          status:       SYNDICATION-REVOKED,
          granted-by:   caller,
          responded-at: stacks-block-height
        }
      )
    )
    (ok true)
  )
)

;; Article owner revokes a previously active syndication grant.
(define-public (revoke-syndication (syndication-id uint))
  (let
    (
      (caller  tx-sender)
      (syn     (unwrap! (map-get? syndications { syndication-id: syndication-id }) ERR-SYNDICATION-NOT-FOUND))
      (article (unwrap! (map-get? articles { article-id: (get article-id syn) }) ERR-ARTICLE-NOT-FOUND))
    )
    (asserts! (is-eq (get owner article) caller)      ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status syn) SYNDICATION-ACTIVE) ERR-NOT-PENDING)
    (map-delete article-syndication-index
      { article-id: (get article-id syn), requester: (get requester syn) }
    )
    (map-set syndications { syndication-id: syndication-id }
      (merge syn
        {
          status:       SYNDICATION-REVOKED,
          responded-at: stacks-block-height
        }
      )
    )
    (ok true)
  )
)

;; ============================================================
;; READ-ONLY FUNCTIONS
;; ============================================================

;; Fetch the full article record.
(define-read-only (get-article (article-id uint))
  (map-get? articles { article-id: article-id })
)

;; Resolve article ID from content hash.
(define-read-only (get-article-by-hash (content-hash (string-ascii 64)))
  (map-get? hash-to-article { content-hash: content-hash })
)

;; Fetch a contributor record by article and slot index.
(define-read-only (get-contributor (article-id uint) (contributor-index uint))
  (map-get? contributors { article-id: article-id, contributor-index: contributor-index })
)

;; Check whether a principal is a contributor on an article, and get their slot.
(define-read-only (get-contributor-info (article-id uint) (contributor principal))
  (map-get? contributor-exists { article-id: article-id, contributor: contributor })
)

;; Fetch a syndication record.
(define-read-only (get-syndication (syndication-id uint))
  (map-get? syndications { syndication-id: syndication-id })
)

;; Look up the syndication for an article + requester pair.
(define-read-only (get-syndication-for-requester (article-id uint) (requester principal))
  (map-get? article-syndication-index { article-id: article-id, requester: requester })
)

;; Check whether a specific syndication grant is currently valid.
(define-read-only (is-syndication-valid (syndication-id uint))
  (ok (syndication-is-valid syndication-id))
)

;; Check whether a given principal holds valid syndication rights for an article.
(define-read-only (has-syndication-rights (article-id uint) (requester principal))
  (match (map-get? article-syndication-index { article-id: article-id, requester: requester })
    ref  (ok (syndication-is-valid (get syndication-id ref)))
    (ok false)
  )
)

;; Fetch a single entry from the ownership transfer history.
(define-read-only (get-transfer-history (article-id uint) (transfer-index uint))
  (map-get? transfer-history { article-id: article-id, transfer-index: transfer-index })
)

;; Get the total number of ownership transfers for an article.
(define-read-only (get-transfer-count (article-id uint))
  (default-to { count: u0 } (map-get? transfer-count { article-id: article-id }))
)

;; Get the total number of articles registered so far.
(define-read-only (get-article-count)
  (- (var-get next-article-id) u1)
)

;; Get the total number of syndication requests ever submitted.
(define-read-only (get-syndication-count)
  (- (var-get next-syndication-id) u1)
)

;; Return the original author regardless of current ownership.
;; Useful for aggregators verifying attribution after ownership transfers.
(define-read-only (get-original-author (article-id uint))
  (match (map-get? articles { article-id: article-id })
    article (ok (get original-author article))
    ERR-ARTICLE-NOT-FOUND
  )
)

;; Check whether an article has been retracted.
(define-read-only (is-retracted (article-id uint))
  (match (map-get? articles { article-id: article-id })
    article (ok (get is-retracted article))
    ERR-ARTICLE-NOT-FOUND
  )
)

;; Check whether an article's license is currently active (not expired, not retracted).
(define-read-only (is-license-active (article-id uint))
  (match (map-get? articles { article-id: article-id })
    article
      (ok
        (and
          (not (get is-retracted article))
          (or
            (is-eq (get license-expiry article) u0)
            (< stacks-block-height (get license-expiry article))
          )
        )
      )
    ERR-ARTICLE-NOT-FOUND
  )
)
