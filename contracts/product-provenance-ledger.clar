
;; title: product-provenance-ledger
;; version: 1.0
;; summary: Smart contract for tracking product provenance throughout the supply chain
;; description: Records every step in a product's journey from manufacturing to delivery with immutable records

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-already-exists (err u103))
(define-constant err-invalid-status (err u104))

;; Data Variables
(define-data-var next-product-id uint u1)

;; Define data structures
(define-map product-details
  { product-id: uint }
  {
    name: (string-ascii 64),
    manufacturer: principal,
    creation-time: uint,
    description: (string-utf8 256),
    identifier: (string-ascii 64) ;; RFID or QR code identifier
  }
)

(define-map product-custody
  { product-id: uint }
  {
    current-custodian: principal,
    status: (string-utf8 16),
    last-updated: uint
  }
)

(define-map custody-history
  { product-id: uint, timestamp: uint }
  {
    custodian: principal,
    location: (string-utf8 128),
    status: (string-utf8 16),
    notes: (string-utf8 256)
  }
)

(define-map quality-checks
  { product-id: uint, timestamp: uint }
  {
    inspector: principal,
    result: (string-ascii 16),
    details: (string-utf8 256)
  }
)

(define-map authorized-participants
  { address: principal }
  {
    role: (string-ascii 32),
    authorized-at: uint,
    status: (string-ascii 16)
  }
)

;; Private functions
(define-private (is-owner)
  (is-eq tx-sender contract-owner)
)

(define-private (is-authorized-participant)
  (match (map-get? authorized-participants { address: tx-sender })
    participant (is-eq (get status participant) "active")
    false
  )
)

(define-private (is-custodian (product-id uint))
  (match (map-get? product-custody { product-id: product-id })
    custody (is-eq (get current-custodian custody) tx-sender)
    false
  )
)

;; Public functions

;; Add authorized participant to the supply chain
(define-public (add-participant (address principal) (role (string-ascii 32)))
  (begin
    (asserts! (is-owner) err-owner-only)
    (asserts! (is-none (map-get? authorized-participants { address: address })) err-already-exists)
    (map-set authorized-participants
      { address: address }
      {
        role: role,
        authorized-at: burn-block-height,
        status: "active"
      }
    )
    (ok true)
  )
)

;; Update participant status (active/inactive)
(define-public (update-participant-status (address principal) (status (string-ascii 16)))
  (begin
    (asserts! (is-owner) err-owner-only)
    (asserts! (or (is-eq status "active") (is-eq status "inactive")) err-invalid-status)
    (ok (match (map-get? authorized-participants { address: address })
          participant
            (begin
              (map-set authorized-participants
                { address: address }
                (merge participant { status: status })
              )
              true
            )
          false
        ))
  )
)

;; Register a new product
(define-public (register-product
                (name (string-ascii 64))
                (description (string-utf8 256))
                (identifier (string-ascii 64)))
  (let
    (
      (product-id (var-get next-product-id))
    )
    (asserts! (is-authorized-participant) err-unauthorized)
    (map-set product-details
      { product-id: product-id }
      {
        name: name,
        manufacturer: tx-sender,
        creation-time: burn-block-height,
        description: description,
        identifier: identifier
      }
    )
    (map-set product-custody
      { product-id: product-id }
      {
        current-custodian: tx-sender,
        status: u"manufactured", ;; This string must be 16 chars or less
        last-updated: burn-block-height
      }
    )
    (map-set custody-history
      { product-id: product-id, timestamp: burn-block-height }
      {
        custodian: tx-sender,
        location: u"manufacturing facility",
        status: u"manufactured",
        notes: u"Initial product creation"
      }
    )
    (var-set next-product-id (+ product-id u1))
    (ok product-id)
  )
)

;; Transfer custody of a product
(define-public (transfer-custody
                (product-id uint)
                (new-custodian principal)
                (location (string-utf8 128))
                (status (string-utf8 16))
                (notes (string-utf8 256)))
  (begin
    (asserts! (is-custodian product-id) err-unauthorized)
    (asserts! (is-some (map-get? authorized-participants { address: new-custodian })) err-unauthorized)
    
    ;; Update current custody and record the custody transfer in history
    (ok (match (map-get? product-custody { product-id: product-id })
          custody
            (begin
              (map-set product-custody
                { product-id: product-id }
                {
                  current-custodian: new-custodian,
                  status: status,
                  last-updated: burn-block-height
                }
              )
              
              ;; Record the custody transfer in history
              (map-set custody-history
                { product-id: product-id, timestamp: burn-block-height }
                {
                  custodian: new-custodian,
                  location: location,
                  status: status,
                  notes: notes
                }
              )
              true
            )
          false
        ))
  )
)

;; Add quality check for a product
(define-public (add-quality-check
                (product-id uint)
                (result (string-ascii 16))
                (details (string-utf8 256)))
  (begin
    (asserts! (is-authorized-participant) err-unauthorized)
    (asserts! (is-some (map-get? product-details { product-id: product-id })) err-not-found)
    
    ;; Record the quality check
    (map-set quality-checks
      { product-id: product-id, timestamp: burn-block-height }
      {
        inspector: tx-sender,
        result: result,
        details: details
      }
    )
    (ok true)
  )
)

;; Read-only functions

;; Get product details
(define-read-only (get-product-details (product-id uint))
  (map-get? product-details { product-id: product-id })
)

;; Get current product custody information
(define-read-only (get-product-custody (product-id uint))
  (map-get? product-custody { product-id: product-id })
)

;; Get custody history at a specific time
(define-read-only (get-custody-history (product-id uint) (timestamp uint))
  (map-get? custody-history { product-id: product-id, timestamp: timestamp })
)

;; Get quality check at a specific time
(define-read-only (get-quality-check (product-id uint) (timestamp uint))
  (map-get? quality-checks { product-id: product-id, timestamp: timestamp })
)

;; Check if an address is an authorized participant
(define-read-only (is-participant-authorized (address principal))
  (match (map-get? authorized-participants { address: address })
    participant (is-eq (get status participant) "active")
    false
  )
)
