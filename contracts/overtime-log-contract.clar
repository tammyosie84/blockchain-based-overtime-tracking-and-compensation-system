;; title: overtime-log-contract
;; version: 1.0.0
;; summary: Records and manages verified overtime work sessions
;; description: Smart contract to record verified overtime work sessions with timestamps,
;;              verification status, and employee information

;;Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-verified (err u102))
(define-constant err-invalid-hours (err u103))
(define-constant err-invalid-session (err u104))
(define-constant err-unauthorized (err u105))
(define-constant err-already-exists (err u106))

;; Maximum hours per session (24 hours)
(define-constant max-hours-per-session u24)

;; Data Variables
(define-data-var session-counter uint u0)
(define-data-var total-overtime-hours uint u0)

;; Data Maps

;; Main overtime session storage
(define-map overtime-sessions
  { session-id: uint }
  {
    employee: principal,
    start-time: uint,
    end-time: uint,
    hours-worked: uint,
    verified: bool,
    verifier: (optional principal),
    session-date: uint,
    notes: (string-ascii 256)
  }
)

;; Employee session tracking
(define-map employee-sessions
  { employee: principal, session-id: uint }
  { exists: bool }
)

;; Employee total hours
(define-map employee-total-hours
  { employee: principal }
  { total-hours: uint, session-count: uint }
)

;; Authorized verifiers
(define-map authorized-verifiers
  { verifier: principal }
  { authorized: bool }
)

;; Public Functions

;; Initialize contract owner as verifier
(define-public (initialize)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set authorized-verifiers { verifier: contract-owner } { authorized: true }))
  )
)

;; Add authorized verifier
(define-public (add-verifier (verifier principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set authorized-verifiers { verifier: verifier } { authorized: true }))
  )
)

;; Remove authorized verifier
(define-public (remove-verifier (verifier principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-delete authorized-verifiers { verifier: verifier }))
  )
)

;; Record new overtime session
(define-public (record-session 
  (employee principal)
  (start-time uint)
  (end-time uint)
  (session-date uint)
  (notes (string-ascii 256))
)
  (let
    (
      (session-id (+ (var-get session-counter) u1))
      (hours-worked (calculate-hours start-time end-time))
    )
    ;; Validations
    (asserts! (> end-time start-time) err-invalid-session)
    (asserts! (<= hours-worked max-hours-per-session) err-invalid-hours)
    (asserts! (> hours-worked u0) err-invalid-hours)
    
    ;; Store session
    (map-set overtime-sessions
      { session-id: session-id }
      {
        employee: employee,
        start-time: start-time,
        end-time: end-time,
        hours-worked: hours-worked,
        verified: false,
        verifier: none,
        session-date: session-date,
        notes: notes
      }
    )
    
    ;; Track employee session
    (map-set employee-sessions
      { employee: employee, session-id: session-id }
      { exists: true }
    )
    
    ;; Update counters
    (var-set session-counter session-id)
    (update-employee-totals employee hours-worked)
    
    (ok session-id)
  )
)

;; Verify overtime session
(define-public (verify-session (session-id uint))
  (let
    (
      (session (unwrap! (map-get? overtime-sessions { session-id: session-id }) err-not-found))
    )
    ;; Check authorization
    (asserts! (is-authorized-verifier tx-sender) err-unauthorized)
    (asserts! (not (get verified session)) err-already-verified)
    
    ;; Update session
    (map-set overtime-sessions
      { session-id: session-id }
      (merge session {
        verified: true,
        verifier: (some tx-sender)
      })
    )
    
    ;; Update total overtime hours
    (var-set total-overtime-hours 
      (+ (var-get total-overtime-hours) (get hours-worked session))
    )
    
    (ok true)
  )
)

;; Update session notes
(define-public (update-session-notes (session-id uint) (notes (string-ascii 256)))
  (let
    (
      (session (unwrap! (map-get? overtime-sessions { session-id: session-id }) err-not-found))
    )
    (asserts! (or 
      (is-eq tx-sender (get employee session))
      (is-authorized-verifier tx-sender)
    ) err-unauthorized)
    
    (ok (map-set overtime-sessions
      { session-id: session-id }
      (merge session { notes: notes })
    ))
  )
)

;; Read-Only Functions

;; Get session details
(define-read-only (get-session (session-id uint))
  (map-get? overtime-sessions { session-id: session-id })
)

;; Check if session exists for employee
(define-read-only (has-session (employee principal) (session-id uint))
  (default-to false 
    (get exists (map-get? employee-sessions { employee: employee, session-id: session-id }))
  )
)

;; Get employee total hours and session count
(define-read-only (get-employee-totals (employee principal))
  (default-to 
    { total-hours: u0, session-count: u0 }
    (map-get? employee-total-hours { employee: employee })
  )
)

;; Get total session count
(define-read-only (get-session-count)
  (ok (var-get session-counter))
)

;; Get total verified overtime hours
(define-read-only (get-total-overtime-hours)
  (ok (var-get total-overtime-hours))
)

;; Check if verifier is authorized
(define-read-only (is-authorized-verifier (verifier principal))
  (default-to false 
    (get authorized (map-get? authorized-verifiers { verifier: verifier }))
  )
)

;; Check if session is verified
(define-read-only (is-session-verified (session-id uint))
  (match (map-get? overtime-sessions { session-id: session-id })
    session (ok (get verified session))
    err-not-found
  )
)

;; Private Functions

;; Calculate hours worked from timestamps
(define-private (calculate-hours (start-time uint) (end-time uint))
  (/ (- end-time start-time) u3600)
)

;; Update employee total hours
(define-private (update-employee-totals (employee principal) (hours uint))
  (let
    (
      (current-totals (get-employee-totals employee))
    )
    (map-set employee-total-hours
      { employee: employee }
      {
        total-hours: (+ (get total-hours current-totals) hours),
        session-count: (+ (get session-count current-totals) u1)
      }
    )
  )
)

