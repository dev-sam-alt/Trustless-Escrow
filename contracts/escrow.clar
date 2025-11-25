;; Trustless Escrow Protocol
;; P2P transaction intermediary service

(define-trait escrow-token
  (
    (transfer (uint principal principal (optional (buff 34))) (response bool uint))
    (get-name () (response (string-ascii 32) uint))
    (get-symbol () (response (string-ascii 10) uint))
    (get-decimals () (response uint uint))
    (get-balance (principal) (response uint uint))
    (get-total-supply () (response uint uint))
    (get-token-uri () (response (optional (string-utf8 256)) uint))
  )
)

(define-constant SERVICE_OWNER tx-sender)
(define-constant ERR_FORBIDDEN (err u600))
(define-constant ERR_INSUFFICIENT (err u601))
(define-constant ERR_EMPTY_AMOUNT (err u602))
(define-constant ERR_SERVICE_HALTED (err u603))
(define-constant ERR_ARBITER_EXISTS (err u604))
(define-constant ERR_NOT_ARBITER (err u605))
(define-constant ERR_ADDRESS_ERROR (err u606))
(define-constant ERR_DEAL_EXISTS (err u607))

(define-fungible-token escrow-credits u75000000000000)

(define-data-var service-title (string-ascii 32) "EscrowToken")
(define-data-var service-symbol (string-ascii 10) "ESCRW")
(define-data-var credit-decimals uint u6)
(define-data-var service-info (optional (string-utf8 256)) none)
(define-data-var service-enabled bool true)

(define-map arbiters principal bool)
(define-map escrow-deals 
  { deal-hash: (buff 32), deal-type: uint }
  { 
    creator: principal,
    counterparty-data: (buff 64),
    locked-amount: uint,
    creation-time: uint,
    released: bool
  }
)

(define-map release-confirmations
  { release-hash: (buff 32), deal-type: uint }
  {
    beneficiary: principal,
    released-amount: uint,
    release-time: uint,
    completed: bool
  }
)

(define-data-var deal-index uint u0)

(define-private (check-address (addr principal))
  (not (is-eq addr (as-contract tx-sender)))
)

(define-read-only (get-name)
  (ok (var-get service-title))
)

(define-read-only (get-symbol)
  (ok (var-get service-symbol))
)

(define-read-only (get-decimals)
  (ok (var-get credit-decimals))
)

(define-read-only (get-balance (holder principal))
  (ok (ft-get-balance escrow-credits holder))
)

(define-read-only (get-total-supply)
  (ok (ft-get-supply escrow-credits))
)

(define-read-only (get-token-uri)
  (ok (var-get service-info))
)

(define-read-only (is-arbiter (address principal))
  (default-to false (map-get? arbiters address))
)

(define-read-only (service-status)
  (ok (var-get service-enabled))
)

(define-read-only (get-escrow-deal (deal-hash (buff 32)) (deal-type uint))
  (map-get? escrow-deals { deal-hash: deal-hash, deal-type: deal-type })
)

(define-read-only (get-release-info (release-hash (buff 32)) (deal-type uint))
  (map-get? release-confirmations { release-hash: release-hash, deal-type: deal-type })
)

(define-public (transfer (credits uint) (owner principal) (receiver principal) (memo (optional (buff 34))))
  (begin
    (asserts! (or (is-eq tx-sender owner) (is-eq contract-caller owner)) ERR_FORBIDDEN)
    (asserts! (> credits u0) ERR_EMPTY_AMOUNT)
    (asserts! (check-address receiver) ERR_ADDRESS_ERROR)
    (try! (ft-transfer? escrow-credits credits owner receiver))
    (match memo info (print info) 0x)
    (ok true)
  )
)

(define-public (create-escrow (amount uint) (deal-type uint) (party-info (buff 64)))
  (let
    (
      (index (var-get deal-index))
      (deal-id (sha256 (concat 
                  (concat (unwrap-panic (to-consensus-buff? tx-sender)) 
                          (unwrap-panic (to-consensus-buff? amount))) 
                  (unwrap-panic (to-consensus-buff? index)))))
    )
    (asserts! (var-get service-enabled) ERR_SERVICE_HALTED)
    (asserts! (> amount u0) ERR_EMPTY_AMOUNT)
    (asserts! (> deal-type u0) ERR_EMPTY_AMOUNT)
    (asserts! (> (len party-info) u0) ERR_ADDRESS_ERROR)
    (asserts! (is-none (map-get? escrow-deals { deal-hash: deal-id, deal-type: deal-type })) ERR_DEAL_EXISTS)
    
    (try! (ft-burn? escrow-credits amount tx-sender))
    
    (map-set escrow-deals
      { deal-hash: deal-id, deal-type: deal-type }
      {
        creator: tx-sender,
        counterparty-data: party-info,
        locked-amount: amount,
        creation-time: block-height,
        released: false
      }
    )
    
    (var-set deal-index (+ index u1))
    
    (print {
      event: "escrow-created",
      deal-id: deal-id,
      creator: tx-sender,
      counterparty: party-info,
      amount: amount,
      type: deal-type
    })
    
    (ok deal-id)
  )
)

(define-public (release-escrow (amount uint) (receiver principal) (deal-type uint) (reference (buff 32)))
  (begin
    (asserts! (var-get service-enabled) ERR_SERVICE_HALTED)
    (asserts! (is-arbiter tx-sender) ERR_FORBIDDEN)
    (asserts! (> amount u0) ERR_EMPTY_AMOUNT)
    (asserts! (check-address receiver) ERR_ADDRESS_ERROR)
    (asserts! (> deal-type u0) ERR_EMPTY_AMOUNT)
    (asserts! (> (len reference) u0) ERR_EMPTY_AMOUNT)
    (asserts! (is-none (map-get? release-confirmations { release-hash: reference, deal-type: deal-type })) ERR_DEAL_EXISTS)
    
    (try! (ft-mint? escrow-credits amount receiver))
    
    (map-set release-confirmations
      { release-hash: reference, deal-type: deal-type }
      {
        beneficiary: receiver,
        released-amount: amount,
        release-time: block-height,
        completed: true
      }
    )
    
    (print {
      event: "escrow-released",
      release-hash: reference,
      beneficiary: receiver,
      amount: amount,
      type: deal-type
    })
    
    (ok true)
  )
)

(define-public (appoint-arbiter (arbiter principal))
  (begin
    (asserts! (is-eq tx-sender SERVICE_OWNER) ERR_FORBIDDEN)
    (asserts! (check-address arbiter) ERR_ADDRESS_ERROR)
    (ok (map-set arbiters arbiter true))
  )
)

(define-public (dismiss-arbiter (arbiter principal))
  (begin
    (asserts! (is-eq tx-sender SERVICE_OWNER) ERR_FORBIDDEN)
    (asserts! (check-address arbiter) ERR_ADDRESS_ERROR)
    (ok (map-set arbiters arbiter false))
  )
)

(define-public (halt-service)
  (begin
    (asserts! (is-eq tx-sender SERVICE_OWNER) ERR_FORBIDDEN)
    (ok (var-set service-enabled (not (var-get service-enabled))))
  )
)

(define-public (set-service-info (new-info (optional (string-utf8 256))))
  (begin
    (asserts! (is-eq tx-sender SERVICE_OWNER) ERR_FORBIDDEN)
    (match new-info
      info (var-set service-info (some info))
      (var-set service-info none)
    )
    (ok true)
  )
)

(begin
  (try! (ft-mint? escrow-credits u37500000000000 SERVICE_OWNER))
)