;; AI Payment Orchestrator Smart Contract
;; Manages payments for AI services and orchestrates transactions

;; Contract constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-insufficient-funds (err u103))
(define-constant err-invalid-amount (err u104))
(define-constant err-service-inactive (err u105))
(define-constant err-payment-exists (err u106))
(define-constant err-invalid-status (err u107))

;; Data variables
(define-data-var platform-fee-percentage uint u250) ;; 2.5% (basis points)
(define-data-var next-service-id uint u1)
(define-data-var next-payment-id uint u1)
(define-data-var timestamp-counter uint u1)
(define-data-var contract-paused bool false)

;; Data maps
(define-map ai-services 
  uint 
  {
    provider: principal,
    name: (string-ascii 64),
    description: (string-ascii 256),
    price-per-unit: uint,
    unit-type: (string-ascii 32), ;; "request", "token", "minute", etc.
    is-active: bool,
    total-earnings: uint,
    service-count: uint
  }
)

(define-map service-providers
  principal
  {
    name: (string-ascii 64),
    reputation-score: uint,
    total-services: uint,
    is-verified: bool,
    join-timestamp: uint
  }
)

(define-map payments
  uint
  {
    user: principal,
    service-id: uint,
    amount: uint,
    units-purchased: uint,
    platform-fee: uint,
    provider-payment: uint,
    status: (string-ascii 16), ;; "pending", "completed", "refunded"
    created-timestamp: uint,
    completed-timestamp: (optional uint)
  }
)

(define-map user-balances principal uint)
(define-map user-service-usage {user: principal, service-id: uint} uint)

;; Helper function to get and increment timestamp
(define-private (get-next-timestamp)
  (let (
    (current-timestamp (var-get timestamp-counter))
  )
    (var-set timestamp-counter (+ current-timestamp u1))
    current-timestamp
  )
)

;; Read-only functions
(define-read-only (get-service (service-id uint))
  (map-get? ai-services service-id)
)

(define-read-only (get-provider (provider principal))
  (map-get? service-providers provider)
)

(define-read-only (get-payment (payment-id uint))
  (map-get? payments payment-id)
)

(define-read-only (get-user-balance (user principal))
  (default-to u0 (map-get? user-balances user))
)

(define-read-only (get-user-service-usage (user principal) (service-id uint))
  (default-to u0 (map-get? user-service-usage {user: user, service-id: service-id}))
)

(define-read-only (get-platform-fee-percentage)
  (var-get platform-fee-percentage)
)

(define-read-only (is-contract-paused)
  (var-get contract-paused)
)

(define-read-only (calculate-payment-breakdown (service-id uint) (units uint))
  (match (map-get? ai-services service-id)
    service-data
    (let (
      (total-amount (* (get price-per-unit service-data) units))
      (platform-fee (/ (* total-amount (var-get platform-fee-percentage)) u10000))
      (provider-payment (- total-amount platform-fee))
    )
      (ok {
        total-amount: total-amount,
        platform-fee: platform-fee,
        provider-payment: provider-payment
      })
    )
    (err err-not-found)
  )
)

;; Public functions

;; Register as AI service provider
(define-public (register-provider (name (string-ascii 64)))
  (let (
    (join-time (get-next-timestamp))
  )
    (asserts! (not (var-get contract-paused)) err-invalid-status)
    (map-set service-providers tx-sender {
      name: name,
      reputation-score: u100,
      total-services: u0,
      is-verified: false,
      join-timestamp: join-time
    })
    (ok true)
  )
)

;; Create AI service
(define-public (create-service 
  (name (string-ascii 64))
  (description (string-ascii 256))
  (price-per-unit uint)
  (unit-type (string-ascii 32))
)
  (let (
    (service-id (var-get next-service-id))
  )
    (asserts! (not (var-get contract-paused)) err-invalid-status)
    (asserts! (is-some (map-get? service-providers tx-sender)) err-unauthorized)
    (asserts! (> price-per-unit u0) err-invalid-amount)
    
    (map-set ai-services service-id {
      provider: tx-sender,
      name: name,
      description: description,
      price-per-unit: price-per-unit,
      unit-type: unit-type,
      is-active: true,
      total-earnings: u0,
      service-count: u0
    })
    
    ;; Update provider stats
    (match (map-get? service-providers tx-sender)
      provider-data
      (map-set service-providers tx-sender 
        (merge provider-data {total-services: (+ (get total-services provider-data) u1)})
      )
      false ;; This should not happen due to assertion above
    )
    
    (var-set next-service-id (+ service-id u1))
    (ok service-id)
  )
)

;; Deposit funds to user balance
(define-public (deposit-funds (amount uint))
  (begin
    (asserts! (not (var-get contract-paused)) err-invalid-status)
    (asserts! (> amount u0) err-invalid-amount)
    (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (map-set user-balances tx-sender 
      (+ (get-user-balance tx-sender) amount)
    )
    (ok amount)
  )
)

;; Create payment for AI service
(define-public (create-payment (service-id uint) (units uint))
  (let (
    (payment-id (var-get next-payment-id))
    (service-data (unwrap! (map-get? ai-services service-id) err-not-found))
    (user-balance (get-user-balance tx-sender))
    (payment-breakdown (unwrap! (calculate-payment-breakdown service-id units) err-not-found))
    (total-amount (get total-amount payment-breakdown))
    (platform-fee (get platform-fee payment-breakdown))
    (provider-payment (get provider-payment payment-breakdown))
    (creation-time (get-next-timestamp))
  )
    (asserts! (not (var-get contract-paused)) err-invalid-status)
    ;; Validate service is active
    (asserts! (get is-active service-data) err-service-inactive)
    
    ;; Validate user has sufficient balance
    (asserts! (>= user-balance total-amount) err-insufficient-funds)
    
    ;; Validate units is greater than 0
    (asserts! (> units u0) err-invalid-amount)
    
    ;; Create payment record
    (map-set payments payment-id {
      user: tx-sender,
      service-id: service-id,
      amount: total-amount,
      units-purchased: units,
      platform-fee: platform-fee,
      provider-payment: provider-payment,
      status: "pending",
      created-timestamp: creation-time,
      completed-timestamp: none
    })
    
    ;; Deduct from user balance
    (map-set user-balances tx-sender (- user-balance total-amount))
    
    (var-set next-payment-id (+ payment-id u1))
    (ok payment-id)
  )
)

;; Complete payment (called by service provider after service delivery)
(define-public (complete-payment (payment-id uint))
  (let (
    (payment-data (unwrap! (map-get? payments payment-id) err-not-found))
    (service-data (unwrap! (map-get? ai-services (get service-id payment-data)) err-not-found))
    (completion-time (get-next-timestamp))
  )
    (asserts! (not (var-get contract-paused)) err-invalid-status)
    ;; Only service provider can complete payment
    (asserts! (is-eq tx-sender (get provider service-data)) err-unauthorized)
    
    ;; Payment must be pending
    (asserts! (is-eq (get status payment-data) "pending") err-invalid-status)
    
    ;; Transfer payment to provider
    (try! (as-contract (stx-transfer? (get provider-payment payment-data) tx-sender (get provider service-data))))
    
    ;; Update payment status
    (map-set payments payment-id 
      (merge payment-data {
        status: "completed",
        completed-timestamp: (some completion-time)
      })
    )
    
    ;; Update service stats
    (map-set ai-services (get service-id payment-data)
      (merge service-data {
        total-earnings: (+ (get total-earnings service-data) (get provider-payment payment-data)),
        service-count: (+ (get service-count service-data) u1)
      })
    )
    
    ;; Update user service usage
    (map-set user-service-usage 
      {user: (get user payment-data), service-id: (get service-id payment-data)}
      (+ (get-user-service-usage (get user payment-data) (get service-id payment-data)) (get units-purchased payment-data))
    )
    
    (ok true)
  )
)

;; Refund payment (only by contract owner in case of disputes)
(define-public (refund-payment (payment-id uint))
  (let (
    (payment-data (unwrap! (map-get? payments payment-id) err-not-found))
    (user-balance (get-user-balance (get user payment-data)))
    (refund-time (get-next-timestamp))
  )
    ;; Only contract owner can refund
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    ;; Payment must be pending
    (asserts! (is-eq (get status payment-data) "pending") err-invalid-status)
    
    ;; Refund to user balance
    (map-set user-balances (get user payment-data) 
      (+ user-balance (get amount payment-data))
    )
    
    ;; Update payment status
    (map-set payments payment-id 
      (merge payment-data {
        status: "refunded",
        completed-timestamp: (some refund-time)
      })
    )
    
    (ok true)
  )
)

;; Withdraw user balance
(define-public (withdraw-funds (amount uint))
  (let (
    (user-balance (get-user-balance tx-sender))
  )
    (asserts! (not (var-get contract-paused)) err-invalid-status)
    (asserts! (<= amount user-balance) err-insufficient-funds)
    (asserts! (> amount u0) err-invalid-amount)
    
    (map-set user-balances tx-sender (- user-balance amount))
    (try! (as-contract (stx-transfer? amount tx-sender tx-sender)))
    
    (ok amount)
  )
)

;; Toggle service active status (only by provider)
(define-public (toggle-service-status (service-id uint))
  (let (
    (service-data (unwrap! (map-get? ai-services service-id) err-not-found))
  )
    (asserts! (not (var-get contract-paused)) err-invalid-status)
    (asserts! (is-eq tx-sender (get provider service-data)) err-unauthorized)
    
    (map-set ai-services service-id 
      (merge service-data {is-active: (not (get is-active service-data))})
    )
    
    (ok (not (get is-active service-data)))
  )
)

;; Update service pricing (only by provider)
(define-public (update-service-price (service-id uint) (new-price uint))
  (let (
    (service-data (unwrap! (map-get? ai-services service-id) err-not-found))
  )
    (asserts! (not (var-get contract-paused)) err-invalid-status)
    (asserts! (is-eq tx-sender (get provider service-data)) err-unauthorized)
    (asserts! (> new-price u0) err-invalid-amount)
    
    (map-set ai-services service-id 
      (merge service-data {price-per-unit: new-price})
    )
    
    (ok new-price)
  )
)

;; Get service list for a provider
(define-read-only (get-provider-services (provider principal))
  (let (
    (provider-data (map-get? service-providers provider))
  )
    (match provider-data
      data (ok (get total-services data))
      (err err-not-found)
    )
  )
)

;; Admin functions (only contract owner)

;; Set platform fee percentage
(define-public (set-platform-fee (new-fee uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-fee u1000) err-invalid-amount) ;; Max 10%
    (var-set platform-fee-percentage new-fee)
    (ok new-fee)
  )
)

;; Verify service provider
(define-public (verify-provider (provider principal))
  (let (
    (provider-data (unwrap! (map-get? service-providers provider) err-not-found))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set service-providers provider 
      (merge provider-data {is-verified: true})
    )
    
    (ok true)
  )
)

;; Update provider reputation (only contract owner)
(define-public (update-provider-reputation (provider principal) (new-score uint))
  (let (
    (provider-data (unwrap! (map-get? service-providers provider) err-not-found))
  )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-score u1000) err-invalid-amount) ;; Max score 1000
    
    (map-set service-providers provider 
      (merge provider-data {reputation-score: new-score})
    )
    
    (ok new-score)
  )
)

;; Withdraw platform fees
(define-public (withdraw-platform-fees (amount uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> amount u0) err-invalid-amount)
    (try! (as-contract (stx-transfer? amount tx-sender contract-owner)))
    (ok amount)
  )
)

;; Emergency pause/unpause contract (only contract owner)
(define-public (pause-contract)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set contract-paused true)
    (ok true)
  )
)

(define-public (unpause-contract)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set contract-paused false)
    (ok true)
  )
)

;; Get current timestamp counter value
(define-read-only (get-current-timestamp)
  (var-get timestamp-counter)
)