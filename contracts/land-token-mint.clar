;; title: land-token-mint
;; version: 1.0.0
;; summary: Tokenizes land parcels into stake-based digital assets
;; description: Manages creation and tracking of fractional land ownership tokens with metadata

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u300))
(define-constant err-not-found (err u301))
(define-constant err-already-exists (err u302))
(define-constant err-unauthorized (err u303))
(define-constant err-invalid-input (err u304))
(define-constant err-insufficient-tokens (err u305))
(define-constant err-parcel-inactive (err u306))

;; Token status constants
(define-constant status-active u1)
(define-constant status-inactive u2)
(define-constant status-pending u3)

;; Data Variables
(define-data-var parcel-counter uint u0)

;; Data Maps

;; Land parcel information
(define-map land-parcels
  { parcel-id: uint }
  {
    owner: principal,
    location: (string-ascii 200),
    area-sqm: uint,
    valuation: uint,
    total-tokens: uint,
    minted-tokens: uint,
    token-price: uint,
    status: uint,
    description: (string-ascii 500),
    created-at: uint,
    updated-at: uint
  }
)

;; Token balances per parcel per holder
(define-map token-balances
  { parcel-id: uint, holder: principal }
  { balance: uint }
)

;; Track total tokens held by an investor across all parcels
(define-map investor-total-tokens
  { investor: principal }
  { total: uint }
)

;; Track parcels owned/created by a principal
(define-map owner-parcels
  { owner: principal, index: uint }
  { parcel-id: uint }
)

(define-map owner-parcel-counter
  { owner: principal }
  { counter: uint }
)

;; Track investors per parcel
(define-map parcel-investors
  { parcel-id: uint, index: uint }
  { investor: principal }
)

(define-map parcel-investor-counter
  { parcel-id: uint }
  { counter: uint }
)

;; Metadata for additional parcel information
(define-map parcel-metadata
  { parcel-id: uint, key: (string-ascii 50) }
  { value: (string-ascii 200) }
)

;; Private Functions

(define-private (is-parcel-owner (parcel-id uint) (caller principal))
  (match (map-get? land-parcels { parcel-id: parcel-id })
    parcel-data (is-eq (get owner parcel-data) caller)
    false
  )
)

(define-private (is-parcel-active (parcel-id uint))
  (match (map-get? land-parcels { parcel-id: parcel-id })
    parcel-data (is-eq (get status parcel-data) status-active)
    false
  )
)

;; Public Functions

;; Register a new land parcel for tokenization
(define-public (register-parcel
  (location (string-ascii 200))
  (area-sqm uint)
  (valuation uint)
  (total-tokens uint)
  (token-price uint)
  (description (string-ascii 500))
  )
  (let
    (
      (new-parcel-id (+ (var-get parcel-counter) u1))
      (owner-count (default-to u0 (get counter (map-get? owner-parcel-counter { owner: tx-sender }))))
    )
    ;; Validate inputs
    (asserts! (> (len location) u0) err-invalid-input)
    (asserts! (> area-sqm u0) err-invalid-input)
    (asserts! (> valuation u0) err-invalid-input)
    (asserts! (> total-tokens u0) err-invalid-input)
    (asserts! (> token-price u0) err-invalid-input)
    
    ;; Create parcel record
    (map-set land-parcels
      { parcel-id: new-parcel-id }
      {
        owner: tx-sender,
        location: location,
        area-sqm: area-sqm,
        valuation: valuation,
        total-tokens: total-tokens,
        minted-tokens: u0,
        token-price: token-price,
        status: status-pending,
        description: description,
        created-at: stacks-block-height,
        updated-at: stacks-block-height
      }
    )
    
    ;; Track owner's parcels
    (map-set owner-parcels
      { owner: tx-sender, index: owner-count }
      { parcel-id: new-parcel-id }
    )
    
    (map-set owner-parcel-counter
      { owner: tx-sender }
      { counter: (+ owner-count u1) }
    )
    
    ;; Initialize investor counter
    (map-set parcel-investor-counter
      { parcel-id: new-parcel-id }
      { counter: u0 }
    )
    
    ;; Increment global counter
    (var-set parcel-counter new-parcel-id)
    
    (ok new-parcel-id)
  )
)

;; Activate parcel for token minting
(define-public (activate-parcel (parcel-id uint))
  (let
    (
      (parcel-data (unwrap! (map-get? land-parcels { parcel-id: parcel-id }) err-not-found))
    )
    ;; Verify ownership
    (asserts! (is-parcel-owner parcel-id tx-sender) err-unauthorized)
    
    ;; Update status
    (map-set land-parcels
      { parcel-id: parcel-id }
      (merge parcel-data {
        status: status-active,
        updated-at: stacks-block-height
      })
    )
    
    (ok true)
  )
)

;; Mint tokens for a parcel
(define-public (mint-tokens (parcel-id uint) (amount uint) (recipient principal))
  (let
    (
      (parcel-data (unwrap! (map-get? land-parcels { parcel-id: parcel-id }) err-not-found))
      (current-balance (default-to u0 (get balance (map-get? token-balances { parcel-id: parcel-id, holder: recipient }))))
      (current-minted (get minted-tokens parcel-data))
      (investor-total (default-to u0 (get total (map-get? investor-total-tokens { investor: recipient }))))
      (investor-count (default-to u0 (get counter (map-get? parcel-investor-counter { parcel-id: parcel-id }))))
    )
    ;; Verify ownership
    (asserts! (is-parcel-owner parcel-id tx-sender) err-unauthorized)
    
    ;; Verify parcel is active
    (asserts! (is-parcel-active parcel-id) err-parcel-inactive)
    
    ;; Validate amount
    (asserts! (> amount u0) err-invalid-input)
    
    ;; Check if enough tokens available
    (asserts! (<= (+ current-minted amount) (get total-tokens parcel-data)) err-insufficient-tokens)
    
    ;; Update token balance
    (map-set token-balances
      { parcel-id: parcel-id, holder: recipient }
      { balance: (+ current-balance amount) }
    )
    
    ;; Update minted tokens count
    (map-set land-parcels
      { parcel-id: parcel-id }
      (merge parcel-data {
        minted-tokens: (+ current-minted amount),
        updated-at: stacks-block-height
      })
    )
    
    ;; Update investor total
    (map-set investor-total-tokens
      { investor: recipient }
      { total: (+ investor-total amount) }
    )
    
    ;; Track new investor if first time
    (if (is-eq current-balance u0)
      (begin
        (map-set parcel-investors
          { parcel-id: parcel-id, index: investor-count }
          { investor: recipient }
        )
        (map-set parcel-investor-counter
          { parcel-id: parcel-id }
          { counter: (+ investor-count u1) }
        )
      )
      true
    )
    
    (ok amount)
  )
)

;; Update parcel valuation and token price
(define-public (update-valuation (parcel-id uint) (new-valuation uint) (new-token-price uint))
  (let
    (
      (parcel-data (unwrap! (map-get? land-parcels { parcel-id: parcel-id }) err-not-found))
    )
    ;; Verify ownership
    (asserts! (is-parcel-owner parcel-id tx-sender) err-unauthorized)
    
    ;; Validate inputs
    (asserts! (> new-valuation u0) err-invalid-input)
    (asserts! (> new-token-price u0) err-invalid-input)
    
    ;; Update parcel
    (map-set land-parcels
      { parcel-id: parcel-id }
      (merge parcel-data {
        valuation: new-valuation,
        token-price: new-token-price,
        updated-at: stacks-block-height
      })
    )
    
    (ok true)
  )
)

;; Deactivate parcel (stop minting)
(define-public (deactivate-parcel (parcel-id uint))
  (let
    (
      (parcel-data (unwrap! (map-get? land-parcels { parcel-id: parcel-id }) err-not-found))
    )
    ;; Verify ownership
    (asserts! (is-parcel-owner parcel-id tx-sender) err-unauthorized)
    
    ;; Update status
    (map-set land-parcels
      { parcel-id: parcel-id }
      (merge parcel-data {
        status: status-inactive,
        updated-at: stacks-block-height
      })
    )
    
    (ok true)
  )
)

;; Add metadata to parcel
(define-public (add-metadata (parcel-id uint) (key (string-ascii 50)) (value (string-ascii 200)))
  (begin
    ;; Verify ownership
    (asserts! (is-parcel-owner parcel-id tx-sender) err-unauthorized)
    
    ;; Validate inputs
    (asserts! (> (len key) u0) err-invalid-input)
    (asserts! (> (len value) u0) err-invalid-input)
    
    ;; Add metadata
    (map-set parcel-metadata
      { parcel-id: parcel-id, key: key }
      { value: value }
    )
    
    (ok true)
  )
)

;; Read-Only Functions

;; Get parcel information
(define-read-only (get-parcel (parcel-id uint))
  (ok (map-get? land-parcels { parcel-id: parcel-id }))
)

;; Get token balance for holder
(define-read-only (get-token-balance (parcel-id uint) (holder principal))
  (ok (default-to u0 (get balance (map-get? token-balances { parcel-id: parcel-id, holder: holder }))))
)

;; Get investor's total tokens across all parcels
(define-read-only (get-investor-total (investor principal))
  (ok (default-to u0 (get total (map-get? investor-total-tokens { investor: investor }))))
)

;; Get total parcels registered
(define-read-only (get-total-parcels)
  (ok (var-get parcel-counter))
)

;; Get owner's parcel by index
(define-read-only (get-owner-parcel (owner principal) (index uint))
  (ok (map-get? owner-parcels { owner: owner, index: index }))
)

;; Get owner's parcel count
(define-read-only (get-owner-parcel-count (owner principal))
  (ok (default-to u0 (get counter (map-get? owner-parcel-counter { owner: owner }))))
)

;; Get investor by index for a parcel
(define-read-only (get-parcel-investor (parcel-id uint) (index uint))
  (ok (map-get? parcel-investors { parcel-id: parcel-id, index: index }))
)

;; Get investor count for a parcel
(define-read-only (get-parcel-investor-count (parcel-id uint))
  (ok (default-to u0 (get counter (map-get? parcel-investor-counter { parcel-id: parcel-id }))))
)

;; Get parcel metadata
(define-read-only (get-metadata (parcel-id uint) (key (string-ascii 50)))
  (ok (map-get? parcel-metadata { parcel-id: parcel-id, key: key }))
)

;; Check if caller is parcel owner
(define-read-only (check-parcel-owner (parcel-id uint) (caller principal))
  (ok (is-parcel-owner parcel-id caller))
)

;; Check if parcel is active
(define-read-only (check-parcel-active (parcel-id uint))
  (ok (is-parcel-active parcel-id))
)

