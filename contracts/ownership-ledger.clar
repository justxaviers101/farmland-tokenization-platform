;; title: ownership-ledger
;; version: 1.0.0
;; summary: Securely records ownership transfers and investor rights
;; description: Tracks token ownership distribution, transfer history, and investor permissions

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u400))
(define-constant err-not-found (err u401))
(define-constant err-unauthorized (err u402))
(define-constant err-invalid-input (err u403))
(define-constant err-insufficient-balance (err u404))
(define-constant err-self-transfer (err u405))
(define-constant err-transfer-locked (err u406))

;; Transfer status constants
(define-constant transfer-pending u1)
(define-constant transfer-completed u2)
(define-constant transfer-cancelled u3)

;; Data Variables
(define-data-var transfer-counter uint u0)

;; Data Maps

;; Token ownership records
(define-map ownership-records
  { parcel-id: uint, owner: principal }
  {
    token-amount: uint,
    acquisition-date: uint,
    last-updated: uint,
    is-locked: bool
  }
)

;; Transfer history
(define-map transfers
  { transfer-id: uint }
  {
    parcel-id: uint,
    from: principal,
    to: principal,
    amount: uint,
    timestamp: uint,
    status: uint,
    notes: (string-ascii 200)
  }
)

;; Track transfers per parcel
(define-map parcel-transfers
  { parcel-id: uint, index: uint }
  { transfer-id: uint }
)

(define-map parcel-transfer-counter
  { parcel-id: uint }
  { counter: uint }
)

;; Track investor's transfers
(define-map investor-transfers
  { investor: principal, index: uint }
  { transfer-id: uint }
)

(define-map investor-transfer-counter
  { investor: principal }
  { counter: uint }
)

;; Investor rights and permissions
(define-map investor-rights
  { parcel-id: uint, investor: principal }
  {
    has-voting-rights: bool,
    has-dividend-rights: bool,
    can-transfer: bool,
    registered-at: uint
  }
)

;; Track ownership percentage
(define-map ownership-percentage
  { parcel-id: uint, investor: principal }
  { percentage: uint }
)

;; Lock transfers for compliance or administrative purposes
(define-map transfer-locks
  { parcel-id: uint, owner: principal }
  {
    is-locked: bool,
    locked-at: uint,
    reason: (string-ascii 200)
  }
)

;; Private Functions

(define-private (has-sufficient-balance (parcel-id uint) (owner principal) (amount uint))
  (match (map-get? ownership-records { parcel-id: parcel-id, owner: owner })
    record-data (>= (get token-amount record-data) amount)
    false
  )
)

(define-private (is-transfer-locked (parcel-id uint) (owner principal))
  (match (map-get? transfer-locks { parcel-id: parcel-id, owner: owner })
    lock-data (get is-locked lock-data)
    false
  )
)

;; Public Functions

;; Record initial ownership
(define-public (record-ownership
  (parcel-id uint)
  (owner principal)
  (token-amount uint)
  )
  (begin
    ;; Validate inputs
    (asserts! (> token-amount u0) err-invalid-input)
    
    ;; Get existing record or default to 0
    (let
      (
        (existing-amount (default-to u0 
          (get token-amount (map-get? ownership-records { parcel-id: parcel-id, owner: owner }))))
      )
      ;; Update or create ownership record
      (map-set ownership-records
        { parcel-id: parcel-id, owner: owner }
        {
          token-amount: (+ existing-amount token-amount),
          acquisition-date: stacks-block-height,
          last-updated: stacks-block-height,
          is-locked: false
        }
      )
      
      ;; Set default investor rights
      (map-set investor-rights
        { parcel-id: parcel-id, investor: owner }
        {
          has-voting-rights: true,
          has-dividend-rights: true,
          can-transfer: true,
          registered-at: stacks-block-height
        }
      )
      
      (ok true)
    )
  )
)

;; Transfer tokens between investors
(define-public (transfer-tokens
  (parcel-id uint)
  (to principal)
  (amount uint)
  (notes (string-ascii 200))
  )
  (let
    (
      (from-record (unwrap! (map-get? ownership-records { parcel-id: parcel-id, owner: tx-sender }) err-not-found))
      (to-amount (default-to u0 
        (get token-amount (map-get? ownership-records { parcel-id: parcel-id, owner: to }))))
      (new-transfer-id (+ (var-get transfer-counter) u1))
      (parcel-transfer-count (default-to u0 
        (get counter (map-get? parcel-transfer-counter { parcel-id: parcel-id }))))
      (from-transfer-count (default-to u0 
        (get counter (map-get? investor-transfer-counter { investor: tx-sender }))))
      (to-transfer-count (default-to u0 
        (get counter (map-get? investor-transfer-counter { investor: to }))))
    )
    ;; Validate
    (asserts! (not (is-eq tx-sender to)) err-self-transfer)
    (asserts! (> amount u0) err-invalid-input)
    (asserts! (has-sufficient-balance parcel-id tx-sender amount) err-insufficient-balance)
    (asserts! (not (is-transfer-locked parcel-id tx-sender)) err-transfer-locked)
    
    ;; Update sender's balance
    (map-set ownership-records
      { parcel-id: parcel-id, owner: tx-sender }
      (merge from-record {
        token-amount: (- (get token-amount from-record) amount),
        last-updated: stacks-block-height
      })
    )
    
    ;; Update recipient's balance
    (map-set ownership-records
      { parcel-id: parcel-id, owner: to }
      {
        token-amount: (+ to-amount amount),
        acquisition-date: stacks-block-height,
        last-updated: stacks-block-height,
        is-locked: false
      }
    )
    
    ;; Set recipient rights if new investor
    (if (is-eq to-amount u0)
      (map-set investor-rights
        { parcel-id: parcel-id, investor: to }
        {
          has-voting-rights: true,
          has-dividend-rights: true,
          can-transfer: true,
          registered-at: stacks-block-height
        }
      )
      true
    )
    
    ;; Record transfer
    (map-set transfers
      { transfer-id: new-transfer-id }
      {
        parcel-id: parcel-id,
        from: tx-sender,
        to: to,
        amount: amount,
        timestamp: stacks-block-height,
        status: transfer-completed,
        notes: notes
      }
    )
    
    ;; Track in parcel history
    (map-set parcel-transfers
      { parcel-id: parcel-id, index: parcel-transfer-count }
      { transfer-id: new-transfer-id }
    )
    
    (map-set parcel-transfer-counter
      { parcel-id: parcel-id }
      { counter: (+ parcel-transfer-count u1) }
    )
    
    ;; Track in investor histories
    (map-set investor-transfers
      { investor: tx-sender, index: from-transfer-count }
      { transfer-id: new-transfer-id }
    )
    
    (map-set investor-transfer-counter
      { investor: tx-sender }
      { counter: (+ from-transfer-count u1) }
    )
    
    (map-set investor-transfers
      { investor: to, index: to-transfer-count }
      { transfer-id: new-transfer-id }
    )
    
    (map-set investor-transfer-counter
      { investor: to }
      { counter: (+ to-transfer-count u1) }
    )
    
    ;; Increment global counter
    (var-set transfer-counter new-transfer-id)
    
    (ok new-transfer-id)
  )
)

;; Update investor rights
(define-public (update-investor-rights
  (parcel-id uint)
  (investor principal)
  (voting-rights bool)
  (dividend-rights bool)
  (transfer-rights bool)
  )
  (begin
    ;; Only contract owner can update rights (could be modified for parcel owner)
    (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
    
    ;; Verify investor exists
    (asserts! (is-some (map-get? ownership-records { parcel-id: parcel-id, owner: investor })) err-not-found)
    
    ;; Update rights
    (map-set investor-rights
      { parcel-id: parcel-id, investor: investor }
      {
        has-voting-rights: voting-rights,
        has-dividend-rights: dividend-rights,
        can-transfer: transfer-rights,
        registered-at: stacks-block-height
      }
    )
    
    (ok true)
  )
)

;; Lock/unlock transfers
(define-public (set-transfer-lock
  (parcel-id uint)
  (owner principal)
  (lock-status bool)
  (reason (string-ascii 200))
  )
  (begin
    ;; Only contract owner can lock transfers
    (asserts! (is-eq tx-sender contract-owner) err-unauthorized)
    
    ;; Set lock
    (map-set transfer-locks
      { parcel-id: parcel-id, owner: owner }
      {
        is-locked: lock-status,
        locked-at: stacks-block-height,
        reason: reason
      }
    )
    
    (ok true)
  )
)

;; Update ownership percentage
(define-public (update-ownership-percentage
  (parcel-id uint)
  (investor principal)
  (percentage uint)
  )
  (begin
    ;; Validate percentage (0-10000 for 0.00% to 100.00%)
    (asserts! (<= percentage u10000) err-invalid-input)
    
    ;; Set percentage
    (map-set ownership-percentage
      { parcel-id: parcel-id, investor: investor }
      { percentage: percentage }
    )
    
    (ok true)
  )
)

;; Read-Only Functions

;; Get ownership record
(define-read-only (get-ownership (parcel-id uint) (owner principal))
  (ok (map-get? ownership-records { parcel-id: parcel-id, owner: owner }))
)

;; Get transfer details
(define-read-only (get-transfer (transfer-id uint))
  (ok (map-get? transfers { transfer-id: transfer-id }))
)

;; Get investor rights
(define-read-only (get-investor-rights (parcel-id uint) (investor principal))
  (ok (map-get? investor-rights { parcel-id: parcel-id, investor: investor }))
)

;; Get ownership percentage
(define-read-only (get-ownership-percentage (parcel-id uint) (investor principal))
  (ok (map-get? ownership-percentage { parcel-id: parcel-id, investor: investor }))
)

;; Get transfer lock status
(define-read-only (get-transfer-lock (parcel-id uint) (owner principal))
  (ok (map-get? transfer-locks { parcel-id: parcel-id, owner: owner }))
)

;; Get parcel transfer by index
(define-read-only (get-parcel-transfer (parcel-id uint) (index uint))
  (ok (map-get? parcel-transfers { parcel-id: parcel-id, index: index }))
)

;; Get parcel transfer count
(define-read-only (get-parcel-transfer-count (parcel-id uint))
  (ok (default-to u0 (get counter (map-get? parcel-transfer-counter { parcel-id: parcel-id }))))
)

;; Get investor transfer by index
(define-read-only (get-investor-transfer (investor principal) (index uint))
  (ok (map-get? investor-transfers { investor: investor, index: index }))
)

;; Get investor transfer count
(define-read-only (get-investor-transfer-count (investor principal))
  (ok (default-to u0 (get counter (map-get? investor-transfer-counter { investor: investor }))))
)

;; Get total transfers
(define-read-only (get-total-transfers)
  (ok (var-get transfer-counter))
)

;; Check if transfer is locked
(define-read-only (check-transfer-locked (parcel-id uint) (owner principal))
  (ok (is-transfer-locked parcel-id owner))
)

