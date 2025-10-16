
;; title: certification-verification-system
;; version: 1.0
;; summary: Smart contract for verifying product certifications
;; description: Validates and records third-party certifications like organic, fair-trade, or sustainability standards

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-status (err u104))
(define-constant err-expired (err u105))

;; Data Variables
(define-data-var next-certification-id uint u1)
(define-data-var next-certifier-id uint u1)

;; Define data structures
(define-map certifiers
  { certifier-id: uint }
  {
    name: (string-ascii 64),
    address: principal,
    certification-types: (list 10 (string-ascii 64)),
    registration-time: uint,
    status: (string-ascii 16) ;; active, suspended, revoked
  }
)

(define-map certifier-by-address
  { address: principal }
  { certifier-id: uint }
)

(define-map certifications
  { certification-id: uint }
  {
    product-id: uint,
    certifier-id: uint,
    certification-type: (string-ascii 64),
    issue-date: uint,
    expiration-date: uint,
    status: (string-ascii 16), ;; valid, revoked, expired
    metadata: (string-utf8 256)
  }
)

(define-map product-certifications
  { product-id: uint }
  { certification-ids: (list 20 uint) }
)

(define-map certification-audit-trail
  { certification-id: uint, timestamp: uint }
  {
    action: (string-utf8 32),
    performed-by: principal,
    details: (string-utf8 256)
  }
)

;; Private functions
(define-private (is-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (is-certifier)
  (is-some (map-get? certifier-by-address { address: tx-sender }))
)

(define-private (get-certifier-id (address principal))
  (match (map-get? certifier-by-address { address: address })
    certifier (get certifier-id certifier)
    u0
  )
)

(define-private (is-valid-certifier (certifier-id uint))
  (match (map-get? certifiers { certifier-id: certifier-id })
    certifier (is-eq (get status certifier) "active")
    false
  )
)

(define-private (append-certification-to-product (product-id uint) (certification-id uint))
  (let
    (
      (current-list (default-to { certification-ids: (list) } (map-get? product-certifications { product-id: product-id })))
    )
    (match (as-max-len? (append (get certification-ids current-list) certification-id) u20)
      success-list (begin
                     (map-set product-certifications
                       { product-id: product-id }
                       { certification-ids: success-list }
                     )
                     true
                   )
      false
    )
  )
)

;; Public functions

;; Register a new certifier
(define-public (register-certifier 
                (name (string-ascii 64)) 
                (address principal) 
                (certification-types (list 10 (string-ascii 64))))
  (let
    (
      (certifier-id (var-get next-certifier-id))
    )
    (asserts! (is-owner) err-owner-only)
    (asserts! (is-none (map-get? certifier-by-address { address: address })) err-already-exists)
    
    ;; Create new certifier
    (map-set certifiers
      { certifier-id: certifier-id }
      {
        name: name,
        address: address,
        certification-types: certification-types,
        registration-time: burn-block-height,
        status: "active"
      }
    )
    
    ;; Index by address for easy lookup
    (map-set certifier-by-address
      { address: address }
      { certifier-id: certifier-id }
    )
    
    ;; Increment ID for next certifier
    (var-set next-certifier-id (+ certifier-id u1))
    (ok certifier-id)
  )
)

;; Update certifier status
(define-public (update-certifier-status (certifier-id uint) (status (string-ascii 16)))
  (begin
    (asserts! (is-owner) err-owner-only)
    (asserts! (or (is-eq status "active") (is-eq status "suspended") (is-eq status "revoked")) err-invalid-status)
    
    (ok (match (map-get? certifiers { certifier-id: certifier-id })
          certifier
            (begin
              (map-set certifiers
                { certifier-id: certifier-id }
                (merge certifier { status: status })
              )
              true
            )
          false
        ))
  )
)

;; Issue a new certification for a product
(define-public (issue-certification
                (product-id uint)
                (certification-type (string-ascii 64))
                (expiration-blocks uint)
                (metadata (string-utf8 256)))
  (let
    (
      (certification-id (var-get next-certification-id))
      (my-certifier-id (get-certifier-id tx-sender))
      (issue-block burn-block-height)
      (expiration-date (+ burn-block-height expiration-blocks))
    )
    (asserts! (is-certifier) err-unauthorized)
    (asserts! (is-valid-certifier my-certifier-id) err-unauthorized)
    
    ;; Create new certification
    (map-set certifications
      { certification-id: certification-id }
      {
        product-id: product-id,
        certifier-id: my-certifier-id,
        certification-type: certification-type,
        issue-date: issue-block,
        expiration-date: expiration-date,
        status: "valid",
        metadata: metadata
      }
    )
    
    ;; Add certification to product's certification list
    (asserts! (append-certification-to-product product-id certification-id) err-not-found)
    
    ;; Record audit trail
    (map-set certification-audit-trail
      { certification-id: certification-id, timestamp: burn-block-height }
      {
        action: u"issue",
        performed-by: tx-sender,
        details: u"Initial certification"
      }
    )
    
    ;; Increment ID for next certification
    (var-set next-certification-id (+ certification-id u1))
    (ok certification-id)
  )
)

;; Revoke a certification
(define-public (revoke-certification (certification-id uint) (reason (string-utf8 256)))
  (begin
    (asserts! (is-certifier) err-unauthorized)
    
    (ok (match (map-get? certifications { certification-id: certification-id })
          certification
            (let
              (
                (my-certifier-id (get-certifier-id tx-sender))
              )
              ;; Check that caller is the original certifier
              (asserts! (is-eq (get certifier-id certification) my-certifier-id) err-unauthorized)
              
              ;; Update certification status
              (map-set certifications
                { certification-id: certification-id }
                (merge certification { status: "revoked" })
              )
              
              ;; Record audit trail
              (map-set certification-audit-trail
                { certification-id: certification-id, timestamp: burn-block-height }
                {
                  action: u"revoke",
                  performed-by: tx-sender,
                  details: reason
                }
              )
              true
            )
          false
      ))
  )
)

;; Update certification metadata
(define-public (update-certification-metadata (certification-id uint) (metadata (string-utf8 256)))
  (begin
    (asserts! (is-certifier) err-unauthorized)
    
    (ok (match (map-get? certifications { certification-id: certification-id })
          certification
            (let
              (
                (my-certifier-id (get-certifier-id tx-sender))
              )
              ;; Check that caller is the original certifier
              (asserts! (is-eq (get certifier-id certification) my-certifier-id) err-unauthorized)
              ;; Check that certification is not revoked or expired
              (asserts! (is-eq (get status certification) "valid") err-invalid-status)
              
              ;; Update certification metadata
              (map-set certifications
                { certification-id: certification-id }
                (merge certification { metadata: metadata })
              )
              
              ;; Record audit trail
              (map-set certification-audit-trail
                { certification-id: certification-id, timestamp: burn-block-height }
                {
                  action: u"update",
                  performed-by: tx-sender,
                  details: u"Updated certification metadata"
                }
              )
              true
            )
          false
      ))
  )
)

;; Renew a certification
(define-public (renew-certification (certification-id uint) (expiration-blocks uint))
  (begin
    (asserts! (is-certifier) err-unauthorized)
    
    (ok (match (map-get? certifications { certification-id: certification-id })
          certification
            (let
              (
                (my-certifier-id (get-certifier-id tx-sender))
                (new-expiration-date (+ burn-block-height expiration-blocks))
              )
              ;; Check that caller is the original certifier
              (asserts! (is-eq (get certifier-id certification) my-certifier-id) err-unauthorized)
              ;; Check that certification is not revoked
              (asserts! (not (is-eq (get status certification) "revoked")) err-invalid-status)
              
              ;; Update certification expiration and status
              (map-set certifications
                { certification-id: certification-id }
                (merge certification { 
                  expiration-date: new-expiration-date,
                  status: "valid"
                })
              )
              
              ;; Record audit trail
              (map-set certification-audit-trail
                { certification-id: certification-id, timestamp: burn-block-height }
                {
                  action: u"renew",
                  performed-by: tx-sender,
                  details: u"Renewed certification"
                }
              )
              true
            )
          false
      ))
  )
)

;; Read-only functions

;; Get certification details
(define-read-only (get-certification (certification-id uint))
  (map-get? certifications { certification-id: certification-id })
)

;; Get certifier details
(define-read-only (get-certifier (certifier-id uint))
  (map-get? certifiers { certifier-id: certifier-id })
)

;; Get certifier ID by address
(define-read-only (get-certifier-by-address (address principal))
  (map-get? certifier-by-address { address: address })
)

;; Get certifications for a product
(define-read-only (get-product-certification-ids (product-id uint))
  (map-get? product-certifications { product-id: product-id })
)

;; Check if a certification is valid
(define-read-only (is-certification-valid (certification-id uint))
  (match (map-get? certifications { certification-id: certification-id })
    certification (and 
                    (is-eq (get status certification) "valid")
                    (>= (get expiration-date certification) burn-block-height)
                    (is-valid-certifier (get certifier-id certification))
                  )
    false
  )
)

;; Get certification audit trail entry
(define-read-only (get-certification-audit (certification-id uint) (timestamp uint))
  (map-get? certification-audit-trail { certification-id: certification-id, timestamp: timestamp })
)
