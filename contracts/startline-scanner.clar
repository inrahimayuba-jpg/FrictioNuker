;; startline-scanner
;; Finds setup steps that repeatedly slow starts
;; Tracks friction points, their frequency, and time impact

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-input (err u103))
(define-constant err-unauthorized (err u104))
(define-constant err-invalid-rating (err u105))

;; Data Variables
(define-data-var friction-counter uint u0)
(define-data-var total-time-lost uint u0)
(define-data-var report-counter uint u0)

;; Data Maps
(define-map frictions
    { friction-id: uint }
    {
        reporter: principal,
        title: (string-ascii 100),
        description: (string-ascii 500),
        time-cost: uint,
        frequency: uint,
        severity: uint,
        created-at: uint,
        is-active: bool
    }
)

(define-map friction-reports
    { report-id: uint }
    {
        friction-id: uint,
        reporter: principal,
        time-encountered: uint,
        reported-at: uint,
        validated: bool
    }
)

(define-map user-friction-history
    { user: principal, friction-id: uint }
    {
        encounter-count: uint,
        total-time-lost: uint,
        last-encounter: uint
    }
)

(define-map friction-validators
    { friction-id: uint, validator: principal }
    {
        validated: bool,
        validation-time: uint
    }
)

(define-map user-stats
    { user: principal }
    {
        total-frictions-reported: uint,
        total-encounters: uint,
        total-time-saved: uint,
        reputation-score: uint
    }
)

;; Private Functions
(define-private (is-valid-severity (severity uint))
    (and (>= severity u1) (<= severity u10))
)

(define-private (calculate-impact-score (time-cost uint) (frequency uint) (severity uint))
    (* (* time-cost frequency) severity)
)

(define-private (increment-friction-counter)
    (begin
        (var-set friction-counter (+ (var-get friction-counter) u1))
        (var-get friction-counter)
    )
)

(define-private (increment-report-counter)
    (begin
        (var-set report-counter (+ (var-get report-counter) u1))
        (var-get report-counter)
    )
)

;; Public Functions

;; Register a new friction point
(define-public (register-friction (title (string-ascii 100)) (description (string-ascii 500)) (time-cost uint) (severity uint))
    (let
        (
            (new-id (increment-friction-counter))
        )
        (asserts! (> (len title) u0) err-invalid-input)
        (asserts! (> time-cost u0) err-invalid-input)
        (asserts! (is-valid-severity severity) err-invalid-rating)
        (ok (map-set frictions
            { friction-id: new-id }
            {
                reporter: tx-sender,
                title: title,
                description: description,
                time-cost: time-cost,
                frequency: u1,
                severity: severity,
                created-at: stacks-block-height,
                is-active: true
            }
        ))
    )
)

;; Report encountering a friction point
(define-public (report-friction-encounter (friction-id uint) (time-spent uint))
    (let
        (
            (friction (unwrap! (map-get? frictions { friction-id: friction-id }) err-not-found))
            (report-id (increment-report-counter))
            (user-history (default-to 
                { encounter-count: u0, total-time-lost: u0, last-encounter: u0 }
                (map-get? user-friction-history { user: tx-sender, friction-id: friction-id })
            ))
        )
        (asserts! (get is-active friction) err-invalid-input)
        (asserts! (> time-spent u0) err-invalid-input)
        
        ;; Update friction frequency
        (map-set frictions
            { friction-id: friction-id }
            (merge friction { frequency: (+ (get frequency friction) u1) })
        )
        
        ;; Create report
        (map-set friction-reports
            { report-id: report-id }
            {
                friction-id: friction-id,
                reporter: tx-sender,
                time-encountered: time-spent,
                reported-at: stacks-block-height,
                validated: false
            }
        )
        
        ;; Update user history
        (map-set user-friction-history
            { user: tx-sender, friction-id: friction-id }
            {
                encounter-count: (+ (get encounter-count user-history) u1),
                total-time-lost: (+ (get total-time-lost user-history) time-spent),
                last-encounter: stacks-block-height
            }
        )
        
        ;; Update global time lost
        (var-set total-time-lost (+ (var-get total-time-lost) time-spent))
        
        (ok report-id)
    )
)

;; Validate a friction report
(define-public (validate-friction (friction-id uint))
    (let
        (
            (friction (unwrap! (map-get? frictions { friction-id: friction-id }) err-not-found))
        )
        (asserts! (get is-active friction) err-invalid-input)
        (map-set friction-validators
            { friction-id: friction-id, validator: tx-sender }
            {
                validated: true,
                validation-time: stacks-block-height
            }
        )
        (ok true)
    )
)

;; Update friction severity by owner
(define-public (update-friction-severity (friction-id uint) (new-severity uint))
    (let
        (
            (friction (unwrap! (map-get? frictions { friction-id: friction-id }) err-not-found))
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        (asserts! (is-valid-severity new-severity) err-invalid-rating)
        (ok (map-set frictions
            { friction-id: friction-id }
            (merge friction { severity: new-severity })
        ))
    )
)

;; Deactivate a friction point
(define-public (deactivate-friction (friction-id uint))
    (let
        (
            (friction (unwrap! (map-get? frictions { friction-id: friction-id }) err-not-found))
        )
        (asserts! (or (is-eq tx-sender contract-owner) (is-eq tx-sender (get reporter friction))) err-unauthorized)
        (ok (map-set frictions
            { friction-id: friction-id }
            (merge friction { is-active: false })
        ))
    )
)

;; Update user reputation
(define-public (update-user-reputation (time-saved uint))
    (let
        (
            (stats (default-to
                { total-frictions-reported: u0, total-encounters: u0, total-time-saved: u0, reputation-score: u0 }
                (map-get? user-stats { user: tx-sender })
            ))
        )
        (ok (map-set user-stats
            { user: tx-sender }
            {
                total-frictions-reported: (get total-frictions-reported stats),
                total-encounters: (get total-encounters stats),
                total-time-saved: (+ (get total-time-saved stats) time-saved),
                reputation-score: (+ (get reputation-score stats) u1)
            }
        ))
    )
)

;; Read-only Functions

;; Get friction details
(define-read-only (get-friction (friction-id uint))
    (map-get? frictions { friction-id: friction-id })
)

;; Get report details
(define-read-only (get-report (report-id uint))
    (map-get? friction-reports { report-id: report-id })
)

;; Get user friction history
(define-read-only (get-user-history (user principal) (friction-id uint))
    (map-get? user-friction-history { user: user, friction-id: friction-id })
)

;; Get user stats
(define-read-only (get-user-stats (user principal))
    (map-get? user-stats { user: user })
)

;; Get total friction count
(define-read-only (get-friction-count)
    (ok (var-get friction-counter))
)

;; Get total time lost across all users
(define-read-only (get-total-time-lost)
    (ok (var-get total-time-lost))
)

;; Get report count
(define-read-only (get-report-count)
    (ok (var-get report-counter))
)

;; Calculate impact score for a friction
(define-read-only (get-impact-score (friction-id uint))
    (match (map-get? frictions { friction-id: friction-id })
        friction (ok (calculate-impact-score 
            (get time-cost friction)
            (get frequency friction)
            (get severity friction)
        ))
        err-not-found
    )
)

;; Check if validator has validated a friction
(define-read-only (has-validated (friction-id uint) (validator principal))
    (map-get? friction-validators { friction-id: friction-id, validator: validator })
)

