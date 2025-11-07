;; one-click-launcher
;; Bundles prerequisites into a single start action
;; Creates and manages launch configurations to eliminate friction

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-already-exists (err u202))
(define-constant err-invalid-input (err u203))
(define-constant err-unauthorized (err u204))
(define-constant err-bundle-inactive (err u205))
(define-constant err-max-steps-exceeded (err u206))
(define-constant max-bundle-steps u20)

;; Data Variables
(define-data-var bundle-counter uint u0)
(define-data-var launch-counter uint u0)
(define-data-var total-launches uint u0)

;; Data Maps
(define-map bundles
    { bundle-id: uint }
    {
        creator: principal,
        name: (string-ascii 100),
        description: (string-ascii 500),
        step-count: uint,
        version: uint,
        created-at: uint,
        updated-at: uint,
        is-active: bool,
        is-public: bool,
        success-count: uint,
        failure-count: uint
    }
)

(define-map bundle-steps
    { bundle-id: uint, step-index: uint }
    {
        step-name: (string-ascii 100),
        step-description: (string-ascii 300),
        estimated-time: uint,
        is-required: bool
    }
)

(define-map bundle-friction-links
    { bundle-id: uint, friction-id: uint }
    {
        linked-at: uint,
        linked-by: principal
    }
)

(define-map launch-history
    { launch-id: uint }
    {
        bundle-id: uint,
        launcher: principal,
        launched-at: uint,
        success: bool,
        time-taken: uint,
        feedback: (string-ascii 200)
    }
)

(define-map user-bundle-usage
    { user: principal, bundle-id: uint }
    {
        usage-count: uint,
        success-count: uint,
        total-time-saved: uint,
        last-used: uint
    }
)

(define-map user-created-bundles
    { user: principal }
    {
        total-bundles: uint,
        active-bundles: uint,
        total-launches-received: uint
    }
)

(define-map bundle-ratings
    { bundle-id: uint, rater: principal }
    {
        rating: uint,
        rated-at: uint
    }
)

(define-map bundle-rating-summary
    { bundle-id: uint }
    {
        total-ratings: uint,
        rating-sum: uint,
        average-rating: uint
    }
)

;; Private Functions
(define-private (is-valid-rating (rating uint))
    (and (>= rating u1) (<= rating u5))
)

(define-private (increment-bundle-counter)
    (begin
        (var-set bundle-counter (+ (var-get bundle-counter) u1))
        (var-get bundle-counter)
    )
)

(define-private (increment-launch-counter)
    (begin
        (var-set launch-counter (+ (var-get launch-counter) u1))
        (var-get launch-counter)
    )
)

(define-private (calculate-average-rating (rating-sum uint) (total-ratings uint))
    (if (> total-ratings u0)
        (/ rating-sum total-ratings)
        u0
    )
)

;; Public Functions

;; Create a new launch bundle
(define-public (create-bundle (name (string-ascii 100)) (description (string-ascii 500)) (is-public bool))
    (let
        (
            (new-id (increment-bundle-counter))
            (creator-stats (default-to
                { total-bundles: u0, active-bundles: u0, total-launches-received: u0 }
                (map-get? user-created-bundles { user: tx-sender })
            ))
        )
        (asserts! (> (len name) u0) err-invalid-input)
        (map-set bundles
            { bundle-id: new-id }
            {
                creator: tx-sender,
                name: name,
                description: description,
                step-count: u0,
                version: u1,
                created-at: stacks-block-height,
                updated-at: stacks-block-height,
                is-active: true,
                is-public: is-public,
                success-count: u0,
                failure-count: u0
            }
        )
        (map-set user-created-bundles
            { user: tx-sender }
            {
                total-bundles: (+ (get total-bundles creator-stats) u1),
                active-bundles: (+ (get active-bundles creator-stats) u1),
                total-launches-received: (get total-launches-received creator-stats)
            }
        )
        (ok new-id)
    )
)

;; Add a step to a bundle
(define-public (add-bundle-step (bundle-id uint) (step-name (string-ascii 100)) (step-description (string-ascii 300)) (estimated-time uint) (is-required bool))
    (let
        (
            (bundle (unwrap! (map-get? bundles { bundle-id: bundle-id }) err-not-found))
            (current-step-count (get step-count bundle))
        )
        (asserts! (is-eq tx-sender (get creator bundle)) err-unauthorized)
        (asserts! (get is-active bundle) err-bundle-inactive)
        (asserts! (< current-step-count max-bundle-steps) err-max-steps-exceeded)
        (asserts! (> (len step-name) u0) err-invalid-input)
        
        (map-set bundle-steps
            { bundle-id: bundle-id, step-index: current-step-count }
            {
                step-name: step-name,
                step-description: step-description,
                estimated-time: estimated-time,
                is-required: is-required
            }
        )
        
        (ok (map-set bundles
            { bundle-id: bundle-id }
            (merge bundle { 
                step-count: (+ current-step-count u1),
                updated-at: stacks-block-height
            })
        ))
    )
)

;; Link bundle to a friction point
(define-public (link-bundle-to-friction (bundle-id uint) (friction-id uint))
    (let
        (
            (bundle (unwrap! (map-get? bundles { bundle-id: bundle-id }) err-not-found))
        )
        (asserts! (or (is-eq tx-sender (get creator bundle)) (get is-public bundle)) err-unauthorized)
        (map-set bundle-friction-links
            { bundle-id: bundle-id, friction-id: friction-id }
            {
                linked-at: stacks-block-height,
                linked-by: tx-sender
            }
        )
        (ok true)
    )
)

;; Launch a bundle and record the outcome
(define-public (launch-bundle (bundle-id uint) (success bool) (time-taken uint) (feedback (string-ascii 200)))
    (let
        (
            (bundle (unwrap! (map-get? bundles { bundle-id: bundle-id }) err-not-found))
            (launch-id (increment-launch-counter))
            (usage (default-to
                { usage-count: u0, success-count: u0, total-time-saved: u0, last-used: u0 }
                (map-get? user-bundle-usage { user: tx-sender, bundle-id: bundle-id })
            ))
        )
        (asserts! (get is-active bundle) err-bundle-inactive)
        
        ;; Record launch history
        (map-set launch-history
            { launch-id: launch-id }
            {
                bundle-id: bundle-id,
                launcher: tx-sender,
                launched-at: stacks-block-height,
                success: success,
                time-taken: time-taken,
                feedback: feedback
            }
        )
        
        ;; Update bundle stats
        (map-set bundles
            { bundle-id: bundle-id }
            (merge bundle {
                success-count: (if success (+ (get success-count bundle) u1) (get success-count bundle)),
                failure-count: (if success (get failure-count bundle) (+ (get failure-count bundle) u1))
            })
        )
        
        ;; Update user usage stats
        (map-set user-bundle-usage
            { user: tx-sender, bundle-id: bundle-id }
            {
                usage-count: (+ (get usage-count usage) u1),
                success-count: (if success (+ (get success-count usage) u1) (get success-count usage)),
                total-time-saved: (+ (get total-time-saved usage) time-taken),
                last-used: stacks-block-height
            }
        )
        
        ;; Increment global launch counter
        (var-set total-launches (+ (var-get total-launches) u1))
        
        (ok launch-id)
    )
)

;; Rate a bundle
(define-public (rate-bundle (bundle-id uint) (rating uint))
    (let
        (
            (bundle (unwrap! (map-get? bundles { bundle-id: bundle-id }) err-not-found))
            (summary (default-to
                { total-ratings: u0, rating-sum: u0, average-rating: u0 }
                (map-get? bundle-rating-summary { bundle-id: bundle-id })
            ))
        )
        (asserts! (get is-active bundle) err-bundle-inactive)
        (asserts! (is-valid-rating rating) err-invalid-input)
        
        (map-set bundle-ratings
            { bundle-id: bundle-id, rater: tx-sender }
            {
                rating: rating,
                rated-at: stacks-block-height
            }
        )
        
        (let
            (
                (new-total (+ (get total-ratings summary) u1))
                (new-sum (+ (get rating-sum summary) rating))
            )
            (map-set bundle-rating-summary
                { bundle-id: bundle-id }
                {
                    total-ratings: new-total,
                    rating-sum: new-sum,
                    average-rating: (calculate-average-rating new-sum new-total)
                }
            )
        )
        (ok true)
    )
)

;; Update bundle visibility
(define-public (toggle-bundle-visibility (bundle-id uint))
    (let
        (
            (bundle (unwrap! (map-get? bundles { bundle-id: bundle-id }) err-not-found))
        )
        (asserts! (is-eq tx-sender (get creator bundle)) err-unauthorized)
        (ok (map-set bundles
            { bundle-id: bundle-id }
            (merge bundle { 
                is-public: (not (get is-public bundle)),
                updated-at: stacks-block-height
            })
        ))
    )
)

;; Deactivate a bundle
(define-public (deactivate-bundle (bundle-id uint))
    (let
        (
            (bundle (unwrap! (map-get? bundles { bundle-id: bundle-id }) err-not-found))
            (creator-stats (default-to
                { total-bundles: u0, active-bundles: u0, total-launches-received: u0 }
                (map-get? user-created-bundles { user: (get creator bundle) })
            ))
        )
        (asserts! (or (is-eq tx-sender contract-owner) (is-eq tx-sender (get creator bundle))) err-unauthorized)
        (map-set bundles
            { bundle-id: bundle-id }
            (merge bundle { is-active: false, updated-at: stacks-block-height })
        )
        (map-set user-created-bundles
            { user: (get creator bundle) }
            (merge creator-stats {
                active-bundles: (if (> (get active-bundles creator-stats) u0)
                    (- (get active-bundles creator-stats) u1)
                    u0
                )
            })
        )
        (ok true)
    )
)

;; Read-only Functions

;; Get bundle details
(define-read-only (get-bundle (bundle-id uint))
    (map-get? bundles { bundle-id: bundle-id })
)

;; Get bundle step
(define-read-only (get-bundle-step (bundle-id uint) (step-index uint))
    (map-get? bundle-steps { bundle-id: bundle-id, step-index: step-index })
)

;; Get launch details
(define-read-only (get-launch (launch-id uint))
    (map-get? launch-history { launch-id: launch-id })
)

;; Get user bundle usage
(define-read-only (get-user-usage (user principal) (bundle-id uint))
    (map-get? user-bundle-usage { user: user, bundle-id: bundle-id })
)

;; Get user's created bundles stats
(define-read-only (get-creator-stats (user principal))
    (map-get? user-created-bundles { user: user })
)

;; Get bundle rating summary
(define-read-only (get-rating-summary (bundle-id uint))
    (map-get? bundle-rating-summary { bundle-id: bundle-id })
)

;; Get user's rating for a bundle
(define-read-only (get-user-rating (bundle-id uint) (user principal))
    (map-get? bundle-ratings { bundle-id: bundle-id, rater: user })
)

;; Get friction link
(define-read-only (get-friction-link (bundle-id uint) (friction-id uint))
    (map-get? bundle-friction-links { bundle-id: bundle-id, friction-id: friction-id })
)

;; Get total bundle count
(define-read-only (get-bundle-count)
    (ok (var-get bundle-counter))
)

;; Get total launches
(define-read-only (get-total-launches)
    (ok (var-get total-launches))
)

;; Calculate bundle success rate
(define-read-only (get-success-rate (bundle-id uint))
    (match (map-get? bundles { bundle-id: bundle-id })
        bundle 
            (let
                (
                    (total (+ (get success-count bundle) (get failure-count bundle)))
                )
                (if (> total u0)
                    (ok (/ (* (get success-count bundle) u100) total))
                    (ok u0)
                )
            )
        err-not-found
    )
)

