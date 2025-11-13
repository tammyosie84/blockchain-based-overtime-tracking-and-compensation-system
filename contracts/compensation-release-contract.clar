;; title: compensation-release-contract
;; version: 1.0.0
;; summary: Calculates and disburses overtime compensation
;; description: Smart contract that calculates and disburses overtime pay based on
;;              approved logs and configurable compensation rates

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-already-paid (err u202))
(define-constant err-insufficient-funds (err u203))
(define-constant err-invalid-amount (err u204))
(define-constant err-unauthorized (err u205))
(define-constant err-invalid-rate (err u206))
(define-constant err-payment-failed (err u207))

;; Default rate: 15 STX per hour (in microstacks: 15000000)
(define-constant default-rate-per-hour u15000000)

;; Minimum and maximum rates
(define-constant min-rate u1000000)
(define-constant max-rate u100000000)

;; Data Variables
(define-data-var payment-counter uint u0)
(define-data-var total-disbursed uint u0)
(define-data-var contract-balance uint u0)
(define-data-var base-rate-per-hour uint default-rate-per-hour)

;; Data Maps

;; Payment records
(define-map payments
  { payment-id: uint }
  {
    employee: principal,
    session-id: uint,
    hours: uint,
    rate-per-hour: uint,
    total-amount: uint,
    paid: bool,
    payment-date: uint,
    approver: principal
  }
)

;; Employee payment history
(define-map employee-payments
  { employee: principal, payment-id: uint }
  { exists: bool }
)

;; Employee compensation summary
(define-map employee-compensation
  { employee: principal }
  {
    total-earned: uint,
    total-paid: uint,
    payment-count: uint,
    pending-amount: uint
  }
)

;; Session payment tracking
(define-map session-payments
  { session-id: uint }
  { payment-id: uint, paid: bool }
)

;; Custom rates for specific employees
(define-map custom-rates
  { employee: principal }
  { rate-per-hour: uint }
)

;; Authorized approvers
(define-map authorized-approvers
  { approver: principal }
  { authorized: bool }
)

;; Public Functions

;; Initialize contract
(define-public (initialize)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set authorized-approvers { approver: contract-owner } { authorized: true }))
  )
)

;; Add authorized approver
(define-public (add-approver (approver principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set authorized-approvers { approver: approver } { authorized: true }))
  )
)

;; Remove authorized approver
(define-public (remove-approver (approver principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-delete authorized-approvers { approver: approver }))
  )
)

;; Set base compensation rate
(define-public (set-base-rate (new-rate uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (>= new-rate min-rate) err-invalid-rate)
    (asserts! (<= new-rate max-rate) err-invalid-rate)
    (ok (var-set base-rate-per-hour new-rate))
  )
)

;; Set custom rate for employee
(define-public (set-custom-rate (employee principal) (rate uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (>= rate min-rate) err-invalid-rate)
    (asserts! (<= rate max-rate) err-invalid-rate)
    (ok (map-set custom-rates { employee: employee } { rate-per-hour: rate }))
  )
)

;; Create payment record for session
(define-public (create-payment
  (employee principal)
  (session-id uint)
  (hours uint)
  (payment-date uint)
)
  (let
    (
      (payment-id (+ (var-get payment-counter) u1))
      (rate (get-employee-rate employee))
      (total-amount (calculate-compensation hours rate))
    )
    ;; Validations
    (asserts! (is-authorized-approver tx-sender) err-unauthorized)
    (asserts! (> hours u0) err-invalid-amount)
    (asserts! (is-none (map-get? session-payments { session-id: session-id })) err-already-paid)
    
    ;; Store payment record
    (map-set payments
      { payment-id: payment-id }
      {
        employee: employee,
        session-id: session-id,
        hours: hours,
        rate-per-hour: rate,
        total-amount: total-amount,
        paid: false,
        payment-date: payment-date,
        approver: tx-sender
      }
    )
    
    ;; Track session payment
    (map-set session-payments
      { session-id: session-id }
      { payment-id: payment-id, paid: false }
    )
    
    ;; Track employee payment
    (map-set employee-payments
      { employee: employee, payment-id: payment-id }
      { exists: true }
    )
    
    ;; Update employee compensation
    (update-employee-compensation employee total-amount false)
    
    ;; Update counter
    (var-set payment-counter payment-id)
    
    (ok payment-id)
  )
)

;; Disburse payment
(define-public (disburse-payment (payment-id uint))
  (let
    (
      (payment (unwrap! (map-get? payments { payment-id: payment-id }) err-not-found))
      (amount (get total-amount payment))
      (employee (get employee payment))
    )
    ;; Validations
    (asserts! (is-authorized-approver tx-sender) err-unauthorized)
    (asserts! (not (get paid payment)) err-already-paid)
    (asserts! (>= (var-get contract-balance) amount) err-insufficient-funds)
    
    ;; Update payment status
    (map-set payments
      { payment-id: payment-id }
      (merge payment { paid: true })
    )
    
    ;; Update session payment status
    (map-set session-payments
      { session-id: (get session-id payment) }
      { payment-id: payment-id, paid: true }
    )
    
    ;; Update balances
    (var-set contract-balance (- (var-get contract-balance) amount))
    (var-set total-disbursed (+ (var-get total-disbursed) amount))
    
    ;; Update employee compensation
    (update-employee-compensation employee amount true)
    
    ;; Transfer would happen here in production with stx-transfer?
    ;; For this implementation, we're tracking internally
    
    (ok amount)
  )
)

;; Fund contract
(define-public (fund-contract (amount uint))
  (begin
    (asserts! (> amount u0) err-invalid-amount)
    ;; In production: (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
    (var-set contract-balance (+ (var-get contract-balance) amount))
    (ok (var-get contract-balance))
  )
)

;; Withdraw funds (owner only)
(define-public (withdraw-funds (amount uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= amount (var-get contract-balance)) err-insufficient-funds)
    (var-set contract-balance (- (var-get contract-balance) amount))
    ;; In production: (try! (as-contract (stx-transfer? amount tx-sender contract-owner)))
    (ok amount)
  )
)

;; Read-Only Functions

;; Get payment details
(define-read-only (get-payment (payment-id uint))
  (map-get? payments { payment-id: payment-id })
)

;; Get session payment info
(define-read-only (get-session-payment (session-id uint))
  (map-get? session-payments { session-id: session-id })
)

;; Get employee compensation summary
(define-read-only (get-employee-compensation (employee principal))
  (default-to
    { total-earned: u0, total-paid: u0, payment-count: u0, pending-amount: u0 }
    (map-get? employee-compensation { employee: employee })
  )
)

;; Get base rate
(define-read-only (get-base-rate)
  (ok (var-get base-rate-per-hour))
)

;; Get employee rate (custom or base)
(define-read-only (get-employee-rate (employee principal))
  (default-to
    (var-get base-rate-per-hour)
    (get rate-per-hour (map-get? custom-rates { employee: employee }))
  )
)

;; Get contract balance
(define-read-only (get-contract-balance)
  (ok (var-get contract-balance))
)

;; Get total disbursed
(define-read-only (get-total-disbursed)
  (ok (var-get total-disbursed))
)

;; Get payment count
(define-read-only (get-payment-count)
  (ok (var-get payment-counter))
)

;; Check if approver is authorized
(define-read-only (is-authorized-approver (approver principal))
  (default-to false
    (get authorized (map-get? authorized-approvers { approver: approver }))
  )
)

;; Check if payment is completed
(define-read-only (is-payment-completed (payment-id uint))
  (match (map-get? payments { payment-id: payment-id })
    payment (ok (get paid payment))
    err-not-found
  )
)

;; Private Functions

;; Calculate compensation amount
(define-private (calculate-compensation (hours uint) (rate-per-hour uint))
  (* hours rate-per-hour)
)

;; Update employee compensation summary
(define-private (update-employee-compensation (employee principal) (amount uint) (is-paid bool))
  (let
    (
      (current (get-employee-compensation employee))
    )
    (if is-paid
      ;; Payment completed
      (map-set employee-compensation
        { employee: employee }
        {
          total-earned: (get total-earned current),
          total-paid: (+ (get total-paid current) amount),
          payment-count: (+ (get payment-count current) u1),
          pending-amount: (- (get pending-amount current) amount)
        }
      )
      ;; Payment created
      (map-set employee-compensation
        { employee: employee }
        {
          total-earned: (+ (get total-earned current) amount),
          total-paid: (get total-paid current),
          payment-count: (get payment-count current),
          pending-amount: (+ (get pending-amount current) amount)
        }
      )
    )
  )
)

