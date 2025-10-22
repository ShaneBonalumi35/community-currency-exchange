;; Inter-Community Trade Contract
;; Facilitates trade between different communities using their respective local currencies
;; Manages trade agreements, tracks cross-community economic relationships, and ensures balanced exchange flows

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u200))
(define-constant ERR-INVALID-AMOUNT (err u201))
(define-constant ERR-COMMUNITY-NOT-FOUND (err u202))
(define-constant ERR-AGREEMENT-EXISTS (err u203))
(define-constant ERR-AGREEMENT-NOT-FOUND (err u204))
(define-constant ERR-INSUFFICIENT-BALANCE (err u205))
(define-constant ERR-TRADE-LIMIT-EXCEEDED (err u206))
(define-constant ERR-AGREEMENT-INACTIVE (err u207))
(define-constant ERR-IMBALANCED-TRADE (err u208))
(define-constant ERR-INVALID-COMMUNITY (err u209))

;; Maximum trade imbalance allowed (20%)
(define-constant MAX-IMBALANCE-PERCENT u20)
(define-constant IMBALANCE-DENOMINATOR u100)

;; Data Variables
(define-data-var total-trades uint u0)
(define-data-var total-communities uint u0)

;; Data Maps

;; Community registry: tracks registered communities
(define-map communities
  { community-id: (string-ascii 32) }
  {
    name: (string-ascii 64),
    currency-id: (string-ascii 32),
    admin: principal,
    active: bool,
    registered-height: uint,
    total-trades: uint
  }
)

;; Trade agreements: bilateral agreements between communities
(define-map trade-agreements
  { from-community: (string-ascii 32), to-community: (string-ascii 32) }
  {
    active: bool,
    trade-limit: uint,
    current-volume: uint,
    created-height: uint,
    last-trade-height: uint,
    total-trades: uint
  }
)

;; Trade balances: tracks net trade flow between communities
(define-map trade-balances
  { from-community: (string-ascii 32), to-community: (string-ascii 32) }
  {
    net-balance: int,
    total-sent: uint,
    total-received: uint
  }
)

;; Community balances: tracks each community's holdings in different currencies
(define-map community-balances
  { community-id: (string-ascii 32), currency-id: (string-ascii 32) }
  { balance: uint }
)

;; Trade history: records individual trades
(define-map trade-records
  { trade-id: uint }
  {
    from-community: (string-ascii 32),
    to-community: (string-ascii 32),
    amount: uint,
    currency-id: (string-ascii 32),
    initiator: principal,
    block-height: uint,
    status: (string-ascii 16)
  }
)

;; Community relationships: tracks economic relationship strength
(define-map community-relationships
  { community-a: (string-ascii 32), community-b: (string-ascii 32) }
  {
    relationship-score: uint,
    total-interactions: uint,
    last-interaction: uint
  }
)

;; Private Functions

;; Validate community exists and is active
(define-private (is-community-valid (community-id (string-ascii 32)))
  (match (map-get? communities { community-id: community-id })
    community (get active community)
    false
  )
)

;; Check if trade agreement is active
(define-private (is-agreement-active (from-community (string-ascii 32)) (to-community (string-ascii 32)))
  (match (map-get? trade-agreements { from-community: from-community, to-community: to-community })
    agreement (get active agreement)
    false
  )
)

;; Calculate trade imbalance percentage
(define-private (calculate-imbalance (sent uint) (received uint))
  (if (is-eq sent u0)
    u0
    (if (> sent received)
      (/ (* (- sent received) IMBALANCE-DENOMINATOR) sent)
      (/ (* (- received sent) IMBALANCE-DENOMINATOR) received)
    )
  )
)

;; Check if trade would create excessive imbalance
(define-private (is-trade-balanced (from-community (string-ascii 32)) (to-community (string-ascii 32)) (amount uint))
  (match (map-get? trade-balances { from-community: from-community, to-community: to-community })
    balance
    (let
      (
        (new-sent (+ (get total-sent balance) amount))
        (current-received (get total-received balance))
        (imbalance (calculate-imbalance new-sent current-received))
      )
      (<= imbalance MAX-IMBALANCE-PERCENT)
    )
    true  ;; First trade is always balanced
  )
)

;; Update trade balance after trade
(define-private (update-trade-balance
  (from-community (string-ascii 32))
  (to-community (string-ascii 32))
  (amount uint))
  (begin
    (match (map-get? trade-balances { from-community: from-community, to-community: to-community })
      balance
      (begin
        (map-set trade-balances
          { from-community: from-community, to-community: to-community }
          {
            net-balance: (- (get net-balance balance) (to-int amount)),
            total-sent: (+ (get total-sent balance) amount),
            total-received: (get total-received balance)
          }
        )
        ;; Update reverse balance
        (match (map-get? trade-balances { from-community: to-community, to-community: from-community })
          reverse-balance
          (map-set trade-balances
            { from-community: to-community, to-community: from-community }
            {
              net-balance: (+ (get net-balance reverse-balance) (to-int amount)),
              total-sent: (get total-sent reverse-balance),
              total-received: (+ (get total-received reverse-balance) amount)
            }
          )
          (map-set trade-balances
            { from-community: to-community, to-community: from-community }
            {
              net-balance: (to-int amount),
              total-sent: u0,
              total-received: amount
            }
          )
        )
        true
      )
      (begin
        (map-set trade-balances
          { from-community: from-community, to-community: to-community }
          {
            net-balance: (- (to-int amount)),
            total-sent: amount,
            total-received: u0
          }
        )
        true
      )
    )
    (ok true)
  )
)

;; Public Functions

;; Register a new community
(define-public (register-community
  (community-id (string-ascii 32))
  (name (string-ascii 64))
  (currency-id (string-ascii 32))
  (admin principal))
  (begin
    (asserts! (is-none (map-get? communities { community-id: community-id })) ERR-AGREEMENT-EXISTS)
    (map-set communities
      { community-id: community-id }
      {
        name: name,
        currency-id: currency-id,
        admin: admin,
        active: true,
        registered-height: stacks-block-height,
        total-trades: u0
      }
    )
    (var-set total-communities (+ (var-get total-communities) u1))
    (ok true)
  )
)

;; Create trade agreement between two communities
(define-public (create-trade-agreement
  (from-community (string-ascii 32))
  (to-community (string-ascii 32))
  (trade-limit uint))
  (let
    (
      (from-comm (unwrap! (map-get? communities { community-id: from-community }) ERR-COMMUNITY-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get admin from-comm)) ERR-NOT-AUTHORIZED)
    (asserts! (is-community-valid from-community) ERR-COMMUNITY-NOT-FOUND)
    (asserts! (is-community-valid to-community) ERR-COMMUNITY-NOT-FOUND)
    (asserts! (not (is-eq from-community to-community)) ERR-INVALID-COMMUNITY)
    (asserts! (is-none (map-get? trade-agreements { from-community: from-community, to-community: to-community })) ERR-AGREEMENT-EXISTS)
    (asserts! (> trade-limit u0) ERR-INVALID-AMOUNT)
    
    (map-set trade-agreements
      { from-community: from-community, to-community: to-community }
      {
        active: true,
        trade-limit: trade-limit,
        current-volume: u0,
        created-height: stacks-block-height,
        last-trade-height: u0,
        total-trades: u0
      }
    )
    (ok true)
  )
)

;; Execute trade between communities
(define-public (execute-trade
  (from-community (string-ascii 32))
  (to-community (string-ascii 32))
  (amount uint)
  (currency-id (string-ascii 32)))
  (let
    (
      (agreement (unwrap! (map-get? trade-agreements { from-community: from-community, to-community: to-community }) ERR-AGREEMENT-NOT-FOUND))
      (trade-id (var-get total-trades))
    )
    (asserts! (is-community-valid from-community) ERR-COMMUNITY-NOT-FOUND)
    (asserts! (is-community-valid to-community) ERR-COMMUNITY-NOT-FOUND)
    (asserts! (get active agreement) ERR-AGREEMENT-INACTIVE)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (<= (+ (get current-volume agreement) amount) (get trade-limit agreement)) ERR-TRADE-LIMIT-EXCEEDED)
    (asserts! (is-trade-balanced from-community to-community amount) ERR-IMBALANCED-TRADE)
    
    ;; Update trade agreement
    (map-set trade-agreements
      { from-community: from-community, to-community: to-community }
      {
        active: (get active agreement),
        trade-limit: (get trade-limit agreement),
        current-volume: (+ (get current-volume agreement) amount),
        created-height: (get created-height agreement),
        last-trade-height: stacks-block-height,
        total-trades: (+ (get total-trades agreement) u1)
      }
    )
    
    ;; Update trade balance
    (unwrap! (update-trade-balance from-community to-community amount) ERR-INVALID-AMOUNT)
    
    ;; Record trade
    (map-set trade-records
      { trade-id: trade-id }
      {
        from-community: from-community,
        to-community: to-community,
        amount: amount,
        currency-id: currency-id,
        initiator: tx-sender,
        block-height: stacks-block-height,
        status: "completed"
      }
    )
    
    ;; Update community trade counts
    (match (map-get? communities { community-id: from-community })
      comm
      (map-set communities
        { community-id: from-community }
        (merge comm { total-trades: (+ (get total-trades comm) u1) })
      )
      false
    )
    
    ;; Update relationship score
    (match (map-get? community-relationships { community-a: from-community, community-b: to-community })
      relationship
      (map-set community-relationships
        { community-a: from-community, community-b: to-community }
        {
          relationship-score: (+ (get relationship-score relationship) u1),
          total-interactions: (+ (get total-interactions relationship) u1),
          last-interaction: stacks-block-height
        }
      )
      (map-set community-relationships
        { community-a: from-community, community-b: to-community }
        {
          relationship-score: u1,
          total-interactions: u1,
          last-interaction: stacks-block-height
        }
      )
    )
    
    (var-set total-trades (+ trade-id u1))
    (ok { trade-id: trade-id, amount: amount })
  )
)

;; Update trade agreement limit
(define-public (update-trade-limit
  (from-community (string-ascii 32))
  (to-community (string-ascii 32))
  (new-limit uint))
  (let
    (
      (agreement (unwrap! (map-get? trade-agreements { from-community: from-community, to-community: to-community }) ERR-AGREEMENT-NOT-FOUND))
      (community (unwrap! (map-get? communities { community-id: from-community }) ERR-COMMUNITY-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get admin community)) ERR-NOT-AUTHORIZED)
    (asserts! (> new-limit u0) ERR-INVALID-AMOUNT)
    
    (map-set trade-agreements
      { from-community: from-community, to-community: to-community }
      (merge agreement { trade-limit: new-limit })
    )
    (ok true)
  )
)

;; Deactivate trade agreement
(define-public (deactivate-agreement
  (from-community (string-ascii 32))
  (to-community (string-ascii 32)))
  (let
    (
      (agreement (unwrap! (map-get? trade-agreements { from-community: from-community, to-community: to-community }) ERR-AGREEMENT-NOT-FOUND))
      (community (unwrap! (map-get? communities { community-id: from-community }) ERR-COMMUNITY-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender (get admin community)) ERR-NOT-AUTHORIZED)
    
    (map-set trade-agreements
      { from-community: from-community, to-community: to-community }
      (merge agreement { active: false })
    )
    (ok true)
  )
)

;; Read-only Functions

;; Get community information
(define-read-only (get-community-info (community-id (string-ascii 32)))
  (map-get? communities { community-id: community-id })
)

;; Get trade agreement details
(define-read-only (get-trade-agreement (from-community (string-ascii 32)) (to-community (string-ascii 32)))
  (map-get? trade-agreements { from-community: from-community, to-community: to-community })
)

;; Get trade balance between communities
(define-read-only (get-trade-balance (from-community (string-ascii 32)) (to-community (string-ascii 32)))
  (map-get? trade-balances { from-community: from-community, to-community: to-community })
)

;; Get trade record by ID
(define-read-only (get-trade-record (trade-id uint))
  (map-get? trade-records { trade-id: trade-id })
)

;; Get community relationship
(define-read-only (get-relationship (community-a (string-ascii 32)) (community-b (string-ascii 32)))
  (map-get? community-relationships { community-a: community-a, community-b: community-b })
)

;; Get total number of trades
(define-read-only (get-total-trades)
  (ok (var-get total-trades))
)

;; Get total number of communities
(define-read-only (get-total-communities)
  (ok (var-get total-communities))
)

;; Check if trade would be balanced
(define-read-only (check-trade-balance
  (from-community (string-ascii 32))
  (to-community (string-ascii 32))
  (amount uint))
  (ok (is-trade-balanced from-community to-community amount))
)

;; title: inter-community-trade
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

