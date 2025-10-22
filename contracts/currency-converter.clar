;; Currency Converter Contract
;; Manages exchange rates between different community currencies and facilitates conversions
;; Tracks liquidity pools, implements fair exchange mechanisms, and prevents arbitrage exploitation

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-INVALID-AMOUNT (err u101))
(define-constant ERR-INSUFFICIENT-LIQUIDITY (err u102))
(define-constant ERR-CURRENCY-NOT-FOUND (err u103))
(define-constant ERR-INVALID-RATE (err u104))
(define-constant ERR-POOL-EXISTS (err u105))
(define-constant ERR-SLIPPAGE-EXCEEDED (err u106))
(define-constant ERR-ZERO-AMOUNT (err u107))

;; Conversion fee (0.3% = 30 basis points)
(define-constant CONVERSION-FEE u30)
(define-constant FEE-DENOMINATOR u10000)

;; Minimum liquidity threshold
(define-constant MIN-LIQUIDITY u1000000)

;; Data Variables
(define-data-var total-fees-collected uint u0)
(define-data-var protocol-paused bool false)

;; Data Maps

;; Currency registry: tracks registered community currencies
(define-map currencies
  { currency-id: (string-ascii 32) }
  {
    name: (string-ascii 64),
    total-supply: uint,
    active: bool,
    creator: principal
  }
)

;; Liquidity pools: tracks available liquidity for currency pairs
(define-map liquidity-pools
  { from-currency: (string-ascii 32), to-currency: (string-ascii 32) }
  {
    from-reserve: uint,
    to-reserve: uint,
    total-conversions: uint,
    total-volume: uint,
    last-update-block: uint
  }
)

;; Exchange rates: stores current exchange rates between currency pairs
(define-map exchange-rates
  { from-currency: (string-ascii 32), to-currency: (string-ascii 32) }
  {
    rate-numerator: uint,
    rate-denominator: uint,
    last-updated: uint
  }
)

;; User balances: tracks user balances for each currency
(define-map user-balances
  { user: principal, currency-id: (string-ascii 32) }
  { balance: uint }
)

;; Conversion history tracking
(define-map conversion-counts
  { user: principal }
  { total-conversions: uint }
)

;; Private Functions

;; Calculate conversion output based on constant product formula
(define-private (calculate-conversion-output (amount-in uint) (reserve-in uint) (reserve-out uint))
  (let
    (
      (amount-in-with-fee (- amount-in (/ (* amount-in CONVERSION-FEE) FEE-DENOMINATOR)))
      (numerator (* amount-in-with-fee reserve-out))
      (denominator (+ reserve-in amount-in-with-fee))
    )
    (if (> denominator u0)
      (ok (/ numerator denominator))
      ERR-INVALID-AMOUNT
    )
  )
)

;; Validate currency exists and is active
(define-private (is-currency-valid (currency-id (string-ascii 32)))
  (match (map-get? currencies { currency-id: currency-id })
    currency (get active currency)
    false
  )
)

;; Calculate fee amount
(define-private (calculate-fee (amount uint))
  (/ (* amount CONVERSION-FEE) FEE-DENOMINATOR)
)

;; Update pool reserves after conversion
(define-private (update-pool-reserves 
  (from-currency (string-ascii 32))
  (to-currency (string-ascii 32))
  (from-amount uint)
  (to-amount uint))
  (match (map-get? liquidity-pools { from-currency: from-currency, to-currency: to-currency })
    pool
    (begin
      (map-set liquidity-pools
        { from-currency: from-currency, to-currency: to-currency }
        {
          from-reserve: (+ (get from-reserve pool) from-amount),
          to-reserve: (- (get to-reserve pool) to-amount),
          total-conversions: (+ (get total-conversions pool) u1),
          total-volume: (+ (get total-volume pool) from-amount),
          last-update-block: stacks-block-height
        }
      )
      (ok true)
    )
    ERR-CURRENCY-NOT-FOUND
  )
)

;; Public Functions

;; Register a new community currency
(define-public (register-currency 
  (currency-id (string-ascii 32))
  (name (string-ascii 64))
  (initial-supply uint))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (map-get? currencies { currency-id: currency-id })) ERR-POOL-EXISTS)
    (asserts! (> initial-supply u0) ERR-INVALID-AMOUNT)
    (map-set currencies
      { currency-id: currency-id }
      {
        name: name,
        total-supply: initial-supply,
        active: true,
        creator: tx-sender
      }
    )
    (ok true)
  )
)

;; Initialize liquidity pool for a currency pair
(define-public (create-liquidity-pool
  (from-currency (string-ascii 32))
  (to-currency (string-ascii 32))
  (from-amount uint)
  (to-amount uint))
  (begin
    (asserts! (is-currency-valid from-currency) ERR-CURRENCY-NOT-FOUND)
    (asserts! (is-currency-valid to-currency) ERR-CURRENCY-NOT-FOUND)
    (asserts! (>= from-amount MIN-LIQUIDITY) ERR-INSUFFICIENT-LIQUIDITY)
    (asserts! (>= to-amount MIN-LIQUIDITY) ERR-INSUFFICIENT-LIQUIDITY)
    (asserts! (is-none (map-get? liquidity-pools { from-currency: from-currency, to-currency: to-currency })) ERR-POOL-EXISTS)
    
    (map-set liquidity-pools
      { from-currency: from-currency, to-currency: to-currency }
      {
        from-reserve: from-amount,
        to-reserve: to-amount,
        total-conversions: u0,
        total-volume: u0,
        last-update-block: stacks-block-height
      }
    )
    
    ;; Set initial exchange rate
    (map-set exchange-rates
      { from-currency: from-currency, to-currency: to-currency }
      {
        rate-numerator: to-amount,
        rate-denominator: from-amount,
        last-updated: stacks-block-height
      }
    )
    (ok true)
  )
)

;; Convert currency from one type to another
(define-public (convert-currency
  (from-currency (string-ascii 32))
  (to-currency (string-ascii 32))
  (amount uint)
  (min-output uint))
  (let
    (
      (pool (unwrap! (map-get? liquidity-pools { from-currency: from-currency, to-currency: to-currency }) ERR-CURRENCY-NOT-FOUND))
      (from-reserve (get from-reserve pool))
      (to-reserve (get to-reserve pool))
      (output-amount (unwrap! (calculate-conversion-output amount from-reserve to-reserve) ERR-INVALID-AMOUNT))
      (fee-amount (calculate-fee amount))
    )
    (asserts! (not (var-get protocol-paused)) ERR-NOT-AUTHORIZED)
    (asserts! (> amount u0) ERR-ZERO-AMOUNT)
    (asserts! (is-currency-valid from-currency) ERR-CURRENCY-NOT-FOUND)
    (asserts! (is-currency-valid to-currency) ERR-CURRENCY-NOT-FOUND)
    (asserts! (<= output-amount to-reserve) ERR-INSUFFICIENT-LIQUIDITY)
    (asserts! (>= output-amount min-output) ERR-SLIPPAGE-EXCEEDED)
    
    ;; Update pool reserves
    (try! (update-pool-reserves from-currency to-currency amount output-amount))
    
    ;; Update total fees collected
    (var-set total-fees-collected (+ (var-get total-fees-collected) fee-amount))
    
    ;; Update user conversion count
    (match (map-get? conversion-counts { user: tx-sender })
      count-data
      (map-set conversion-counts
        { user: tx-sender }
        { total-conversions: (+ (get total-conversions count-data) u1) }
      )
      (map-set conversion-counts
        { user: tx-sender }
        { total-conversions: u1 }
      )
    )
    
    (ok { amount-out: output-amount, fee-paid: fee-amount })
  )
)

;; Add liquidity to existing pool
(define-public (add-liquidity
  (from-currency (string-ascii 32))
  (to-currency (string-ascii 32))
  (from-amount uint)
  (to-amount uint))
  (let
    (
      (pool (unwrap! (map-get? liquidity-pools { from-currency: from-currency, to-currency: to-currency }) ERR-CURRENCY-NOT-FOUND))
    )
    (asserts! (> from-amount u0) ERR-ZERO-AMOUNT)
    (asserts! (> to-amount u0) ERR-ZERO-AMOUNT)
    
    (map-set liquidity-pools
      { from-currency: from-currency, to-currency: to-currency }
      {
        from-reserve: (+ (get from-reserve pool) from-amount),
        to-reserve: (+ (get to-reserve pool) to-amount),
        total-conversions: (get total-conversions pool),
        total-volume: (get total-volume pool),
        last-update-block: stacks-block-height
      }
    )
    (ok true)
  )
)

;; Toggle protocol pause state (emergency function)
(define-public (toggle-pause)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (var-set protocol-paused (not (var-get protocol-paused)))
    (ok (var-get protocol-paused))
  )
)

;; Read-only Functions

;; Get currency information
(define-read-only (get-currency-info (currency-id (string-ascii 32)))
  (map-get? currencies { currency-id: currency-id })
)

;; Get liquidity pool information
(define-read-only (get-pool-info (from-currency (string-ascii 32)) (to-currency (string-ascii 32)))
  (map-get? liquidity-pools { from-currency: from-currency, to-currency: to-currency })
)

;; Get current exchange rate
(define-read-only (get-exchange-rate (from-currency (string-ascii 32)) (to-currency (string-ascii 32)))
  (map-get? exchange-rates { from-currency: from-currency, to-currency: to-currency })
)

;; Get total fees collected
(define-read-only (get-total-fees)
  (ok (var-get total-fees-collected))
)

;; Get user conversion count
(define-read-only (get-user-conversions (user principal))
  (match (map-get? conversion-counts { user: user })
    count-data (ok (get total-conversions count-data))
    (ok u0)
  )
)

;; Check if protocol is paused
(define-read-only (is-paused)
  (ok (var-get protocol-paused))
)

;; Estimate conversion output
(define-read-only (estimate-conversion
  (from-currency (string-ascii 32))
  (to-currency (string-ascii 32))
  (amount uint))
  (match (map-get? liquidity-pools { from-currency: from-currency, to-currency: to-currency })
    pool
    (calculate-conversion-output amount (get from-reserve pool) (get to-reserve pool))
    ERR-CURRENCY-NOT-FOUND
  )
)

;; title: currency-converter
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

