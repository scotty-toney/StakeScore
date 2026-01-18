;; title: StakeScore
;; version: 1.0.0
;; summary: Staking behavior reputation oracle
;; description: Tracks commitment duration, early withdrawal penalties, and compound
;;              participation with time-lock weighted scoring for staking reputation.

;; ============================================
;; CONSTANTS
;; ============================================

;; Contract owner
(define-constant CONTRACT-OWNER tx-sender)

;; Error codes
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-INVALID-AMOUNT (err u101))
(define-constant ERR-NO-STAKE-FOUND (err u102))
(define-constant ERR-STAKE-STILL-LOCKED (err u103))
(define-constant ERR-INVALID-LOCK-PERIOD (err u104))
(define-constant ERR-INSUFFICIENT-BALANCE (err u105))
(define-constant ERR-ALREADY-STAKED (err u106))
(define-constant ERR-NOTHING-TO-COMPOUND (err u107))
(define-constant ERR-ZERO-AMOUNT (err u108))

;; Time constants (in blocks, ~10 min per block)
(define-constant BLOCKS-PER-DAY u144)
(define-constant BLOCKS-PER-WEEK u1008)
(define-constant BLOCKS-PER-MONTH u4320)
(define-constant BLOCKS-PER-YEAR u52560)

;; Lock period tiers (in blocks)
(define-constant LOCK-TIER-1 u1008)      ;; 1 week
(define-constant LOCK-TIER-2 u4320)      ;; 1 month
(define-constant LOCK-TIER-3 u12960)     ;; 3 months
(define-constant LOCK-TIER-4 u25920)     ;; 6 months
(define-constant LOCK-TIER-5 u52560)     ;; 1 year

;; Score multipliers (basis points - 10000 = 1x)
(define-constant SCORE-MULTIPLIER-TIER-1 u10000)  ;; 1x for 1 week
(define-constant SCORE-MULTIPLIER-TIER-2 u12500)  ;; 1.25x for 1 month
(define-constant SCORE-MULTIPLIER-TIER-3 u15000)  ;; 1.5x for 3 months
(define-constant SCORE-MULTIPLIER-TIER-4 u20000)  ;; 2x for 6 months
(define-constant SCORE-MULTIPLIER-TIER-5 u30000)  ;; 3x for 1 year

;; Early withdrawal penalty (percentage in basis points)
(define-constant EARLY-WITHDRAWAL-PENALTY u2500)  ;; 25% penalty

;; Compound bonus (basis points added to score per compound action)
(define-constant COMPOUND-BONUS u500)  ;; 5% bonus per compound

;; Maximum score cap
(define-constant MAX-SCORE u1000000)

;; ============================================
;; DATA VARIABLES
;; ============================================

;; Total staked amount across all users
(define-data-var total-staked uint u0)

;; Total penalties collected
(define-data-var total-penalties uint u0)

;; Contract paused state
(define-data-var contract-paused bool false)

;; ============================================
;; DATA MAPS
;; ============================================

;; Primary stake information for each user
(define-map stakes
    principal
    {
        amount: uint,
        start-block: uint,
        lock-end-block: uint,
        lock-period: uint,
        compound-count: uint,
        last-compound-block: uint
    }
)

;; Reputation score tracking
(define-map reputation-scores
    principal
    {
        base-score: uint,
        penalty-count: uint,
        total-penalties-paid: uint,
        successful-completions: uint,
        compound-participations: uint,
        last-updated-block: uint
    }
)

;; Historical stake data for analytics
(define-map stake-history
    principal
    {
        total-staked-all-time: uint,
        total-withdrawn: uint,
        early-withdrawals: uint,
        completed-stakes: uint
    }
)

;; Authorized oracle updaters
(define-map authorized-oracles principal bool)

;; ============================================
;; PRIVATE FUNCTIONS
;; ============================================

;; Check if caller is contract owner
(define-private (is-owner)
    (is-eq tx-sender CONTRACT-OWNER)
)

;; Check if caller is authorized oracle
(define-private (is-authorized-oracle)
    (default-to false (map-get? authorized-oracles tx-sender))
)

;; Get lock period multiplier based on tier
(define-private (get-lock-multiplier (lock-period uint))
    (if (<= lock-period LOCK-TIER-1)
        SCORE-MULTIPLIER-TIER-1
        (if (<= lock-period LOCK-TIER-2)
            SCORE-MULTIPLIER-TIER-2
            (if (<= lock-period LOCK-TIER-3)
                SCORE-MULTIPLIER-TIER-3
                (if (<= lock-period LOCK-TIER-4)
                    SCORE-MULTIPLIER-TIER-4
                    SCORE-MULTIPLIER-TIER-5
                )
            )
        )
    )
)

;; Calculate time-weighted score contribution
(define-private (calculate-time-weighted-score (amount uint) (lock-period uint) (compound-count uint))
    (let
        (
            (lock-multiplier (get-lock-multiplier lock-period))
            (compound-bonus-total (* compound-count COMPOUND-BONUS))
            (base-contribution (/ (* amount lock-multiplier) u10000))
            (with-compound-bonus (/ (* base-contribution (+ u10000 compound-bonus-total)) u10000))
        )
        (if (> with-compound-bonus MAX-SCORE)
            MAX-SCORE
            with-compound-bonus
        )
    )
)

;; Calculate early withdrawal penalty amount
(define-private (calculate-penalty (amount uint))
    (/ (* amount EARLY-WITHDRAWAL-PENALTY) u10000)
)

;; Update user reputation after successful completion
(define-private (update-reputation-completion (user principal) (score-contribution uint))
    (let
        (
            (current-reputation (default-to
                {
                    base-score: u0,
                    penalty-count: u0,
                    total-penalties-paid: u0,
                    successful-completions: u0,
                    compound-participations: u0,
                    last-updated-block: u0
                }
                (map-get? reputation-scores user)
            ))
            (new-base-score (+ (get base-score current-reputation) score-contribution))
            (capped-score (if (> new-base-score MAX-SCORE) MAX-SCORE new-base-score))
        )
        (map-set reputation-scores user
            (merge current-reputation {
                base-score: capped-score,
                successful-completions: (+ (get successful-completions current-reputation) u1),
                last-updated-block: stacks-block-height
            })
        )
    )
)

;; Update user reputation after early withdrawal (penalty)
(define-private (update-reputation-penalty (user principal) (penalty-amount uint))
    (let
        (
            (current-reputation (default-to
                {
                    base-score: u0,
                    penalty-count: u0,
                    total-penalties-paid: u0,
                    successful-completions: u0,
                    compound-participations: u0,
                    last-updated-block: u0
                }
                (map-get? reputation-scores user)
            ))
            (current-score (get base-score current-reputation))
            (score-reduction (/ penalty-amount u10))
            (new-score (if (> current-score score-reduction)
                          (- current-score score-reduction)
                          u0))
        )
        (map-set reputation-scores user
            (merge current-reputation {
                base-score: new-score,
                penalty-count: (+ (get penalty-count current-reputation) u1),
                total-penalties-paid: (+ (get total-penalties-paid current-reputation) penalty-amount),
                last-updated-block: stacks-block-height
            })
        )
    )
)

;; Update stake history
(define-private (update-stake-history (user principal) (amount uint) (is-early-withdrawal bool))
    (let
        (
            (current-history (default-to
                {
                    total-staked-all-time: u0,
                    total-withdrawn: u0,
                    early-withdrawals: u0,
                    completed-stakes: u0
                }
                (map-get? stake-history user)
            ))
        )
        (map-set stake-history user
            {
                total-staked-all-time: (get total-staked-all-time current-history),
                total-withdrawn: (+ (get total-withdrawn current-history) amount),
                early-withdrawals: (if is-early-withdrawal
                    (+ (get early-withdrawals current-history) u1)
                    (get early-withdrawals current-history)),
                completed-stakes: (if is-early-withdrawal
                    (get completed-stakes current-history)
                    (+ (get completed-stakes current-history) u1))
            }
        )
    )
)

;; ============================================
;; PUBLIC FUNCTIONS
;; ============================================

;; Stake STX with a specified lock period
(define-public (stake (amount uint) (lock-period uint))
    (let
        (
            (caller tx-sender)
            (existing-stake (map-get? stakes caller))
        )
        ;; Validations
        (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
        (asserts! (> amount u0) ERR-ZERO-AMOUNT)
        (asserts! (is-none existing-stake) ERR-ALREADY-STAKED)
        (asserts! (>= lock-period LOCK-TIER-1) ERR-INVALID-LOCK-PERIOD)
        (asserts! (<= lock-period LOCK-TIER-5) ERR-INVALID-LOCK-PERIOD)

        ;; Transfer STX to contract
        (try! (stx-transfer? amount caller (as-contract tx-sender)))

        ;; Create stake record
        (map-set stakes caller
            {
                amount: amount,
                start-block: stacks-block-height,
                lock-end-block: (+ stacks-block-height lock-period),
                lock-period: lock-period,
                compound-count: u0,
                last-compound-block: stacks-block-height
            }
        )

        ;; Update stake history
        (let
            (
                (current-history (default-to
                    {
                        total-staked-all-time: u0,
                        total-withdrawn: u0,
                        early-withdrawals: u0,
                        completed-stakes: u0
                    }
                    (map-get? stake-history caller)
                ))
            )
            (map-set stake-history caller
                (merge current-history {
                    total-staked-all-time: (+ (get total-staked-all-time current-history) amount)
                })
            )
        )

        ;; Update total staked
        (var-set total-staked (+ (var-get total-staked) amount))

        (ok {
            staked-amount: amount,
            lock-end-block: (+ stacks-block-height lock-period),
            lock-multiplier: (get-lock-multiplier lock-period)
        })
    )
)

;; Compound stake (add rewards or additional stake)
(define-public (compound (additional-amount uint))
    (let
        (
            (caller tx-sender)
            (stake-data (unwrap! (map-get? stakes caller) ERR-NO-STAKE-FOUND))
        )
        ;; Validations
        (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
        (asserts! (> additional-amount u0) ERR-ZERO-AMOUNT)

        ;; Transfer additional STX
        (try! (stx-transfer? additional-amount caller (as-contract tx-sender)))

        ;; Update stake with compound
        (map-set stakes caller
            (merge stake-data {
                amount: (+ (get amount stake-data) additional-amount),
                compound-count: (+ (get compound-count stake-data) u1),
                last-compound-block: stacks-block-height
            })
        )

        ;; Update reputation for compound participation
        (let
            (
                (current-reputation (default-to
                    {
                        base-score: u0,
                        penalty-count: u0,
                        total-penalties-paid: u0,
                        successful-completions: u0,
                        compound-participations: u0,
                        last-updated-block: u0
                    }
                    (map-get? reputation-scores caller)
                ))
            )
            (map-set reputation-scores caller
                (merge current-reputation {
                    compound-participations: (+ (get compound-participations current-reputation) u1),
                    last-updated-block: stacks-block-height
                })
            )
        )

        ;; Update total staked
        (var-set total-staked (+ (var-get total-staked) additional-amount))

        ;; Update stake history
        (let
            (
                (current-history (default-to
                    {
                        total-staked-all-time: u0,
                        total-withdrawn: u0,
                        early-withdrawals: u0,
                        completed-stakes: u0
                    }
                    (map-get? stake-history caller)
                ))
            )
            (map-set stake-history caller
                (merge current-history {
                    total-staked-all-time: (+ (get total-staked-all-time current-history) additional-amount)
                })
            )
        )

        (ok {
            new-total-amount: (+ (get amount stake-data) additional-amount),
            compound-count: (+ (get compound-count stake-data) u1)
        })
    )
)

;; Withdraw stake (with potential early withdrawal penalty)
(define-public (withdraw)
    (let
        (
            (caller tx-sender)
            (stake-data (unwrap! (map-get? stakes caller) ERR-NO-STAKE-FOUND))
            (staked-amount (get amount stake-data))
            (lock-end (get lock-end-block stake-data))
            (is-early (< stacks-block-height lock-end))
            (penalty (if is-early (calculate-penalty staked-amount) u0))
            (withdrawal-amount (- staked-amount penalty))
        )
        ;; Validations
        (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
        (asserts! (> staked-amount u0) ERR-INVALID-AMOUNT)

        ;; Transfer STX back to user (minus any penalty)
        (try! (as-contract (stx-transfer? withdrawal-amount tx-sender caller)))

        ;; Handle reputation updates
        (if is-early
            (begin
                (update-reputation-penalty caller penalty)
                (var-set total-penalties (+ (var-get total-penalties) penalty))
            )
            (let
                (
                    (score-contribution (calculate-time-weighted-score
                        staked-amount
                        (get lock-period stake-data)
                        (get compound-count stake-data)
                    ))
                )
                (update-reputation-completion caller score-contribution)
            )
        )

        ;; Update stake history
        (update-stake-history caller withdrawal-amount is-early)

        ;; Clear stake record
        (map-delete stakes caller)

        ;; Update total staked
        (var-set total-staked (- (var-get total-staked) staked-amount))

        (ok {
            withdrawn-amount: withdrawal-amount,
            penalty-paid: penalty,
            was-early-withdrawal: is-early
        })
    )
)

;; Extend lock period for existing stake
(define-public (extend-lock (additional-blocks uint))
    (let
        (
            (caller tx-sender)
            (stake-data (unwrap! (map-get? stakes caller) ERR-NO-STAKE-FOUND))
            (current-lock-end (get lock-end-block stake-data))
            (new-lock-end (+ current-lock-end additional-blocks))
            (new-total-lock-period (+ (get lock-period stake-data) additional-blocks))
        )
        ;; Validations
        (asserts! (not (var-get contract-paused)) ERR-NOT-AUTHORIZED)
        (asserts! (> additional-blocks u0) ERR-INVALID-LOCK-PERIOD)
        (asserts! (<= new-total-lock-period LOCK-TIER-5) ERR-INVALID-LOCK-PERIOD)

        ;; Update stake with extended lock
        (map-set stakes caller
            (merge stake-data {
                lock-end-block: new-lock-end,
                lock-period: new-total-lock-period
            })
        )

        (ok {
            new-lock-end-block: new-lock-end,
            new-lock-multiplier: (get-lock-multiplier new-total-lock-period)
        })
    )
)

;; ============================================
;; ADMIN FUNCTIONS
;; ============================================

;; Add authorized oracle
(define-public (add-oracle (oracle-address principal))
    (begin
        (asserts! (is-owner) ERR-NOT-AUTHORIZED)
        (map-set authorized-oracles oracle-address true)
        (ok true)
    )
)

;; Remove authorized oracle
(define-public (remove-oracle (oracle-address principal))
    (begin
        (asserts! (is-owner) ERR-NOT-AUTHORIZED)
        (map-delete authorized-oracles oracle-address)
        (ok true)
    )
)

;; Pause contract
(define-public (pause-contract)
    (begin
        (asserts! (is-owner) ERR-NOT-AUTHORIZED)
        (var-set contract-paused true)
        (ok true)
    )
)

;; Unpause contract
(define-public (unpause-contract)
    (begin
        (asserts! (is-owner) ERR-NOT-AUTHORIZED)
        (var-set contract-paused false)
        (ok true)
    )
)

;; Withdraw collected penalties (admin only)
(define-public (withdraw-penalties (recipient principal))
    (let
        (
            (penalties (var-get total-penalties))
        )
        (asserts! (is-owner) ERR-NOT-AUTHORIZED)
        (asserts! (> penalties u0) ERR-ZERO-AMOUNT)

        (try! (as-contract (stx-transfer? penalties tx-sender recipient)))
        (var-set total-penalties u0)
        (ok penalties)
    )
)

;; Oracle function: Manually adjust reputation score
(define-public (oracle-adjust-score (user principal) (adjustment int))
    (let
        (
            (current-reputation (default-to
                {
                    base-score: u0,
                    penalty-count: u0,
                    total-penalties-paid: u0,
                    successful-completions: u0,
                    compound-participations: u0,
                    last-updated-block: u0
                }
                (map-get? reputation-scores user)
            ))
            (current-score (get base-score current-reputation))
            (new-score (if (< adjustment 0)
                (let ((abs-adjustment (to-uint (* adjustment -1))))
                    (if (> current-score abs-adjustment)
                        (- current-score abs-adjustment)
                        u0))
                (+ current-score (to-uint adjustment))))
            (capped-score (if (> new-score MAX-SCORE) MAX-SCORE new-score))
        )
        (asserts! (or (is-owner) (is-authorized-oracle)) ERR-NOT-AUTHORIZED)

        (map-set reputation-scores user
            (merge current-reputation {
                base-score: capped-score,
                last-updated-block: stacks-block-height
            })
        )
        (ok capped-score)
    )
)

;; ============================================
;; READ-ONLY FUNCTIONS
;; ============================================

;; Get stake information for a user
(define-read-only (get-stake (user principal))
    (map-get? stakes user)
)

;; Get reputation score for a user
(define-read-only (get-reputation (user principal))
    (map-get? reputation-scores user)
)

;; Get stake history for a user
(define-read-only (get-stake-history (user principal))
    (map-get? stake-history user)
)

;; Get computed reputation score with all bonuses
(define-read-only (get-computed-score (user principal))
    (let
        (
            (reputation (default-to
                {
                    base-score: u0,
                    penalty-count: u0,
                    total-penalties-paid: u0,
                    successful-completions: u0,
                    compound-participations: u0,
                    last-updated-block: u0
                }
                (map-get? reputation-scores user)
            ))
            (stake-data (map-get? stakes user))
        )
        (match stake-data
            stake-info
            (calculate-time-weighted-score
                (get amount stake-info)
                (get lock-period stake-info)
                (get compound-count stake-info)
            )
            (get base-score reputation)
        )
    )
)

;; Check if stake is currently locked
(define-read-only (is-stake-locked (user principal))
    (match (map-get? stakes user)
        stake-data (< stacks-block-height (get lock-end-block stake-data))
        false
    )
)

;; Get remaining lock time in blocks
(define-read-only (get-remaining-lock-time (user principal))
    (match (map-get? stakes user)
        stake-data
        (let
            (
                (lock-end (get lock-end-block stake-data))
            )
            (if (> lock-end stacks-block-height)
                (some (- lock-end stacks-block-height))
                (some u0)
            )
        )
        none
    )
)

;; Get potential early withdrawal penalty
(define-read-only (get-early-withdrawal-penalty (user principal))
    (match (map-get? stakes user)
        stake-data
        (if (< stacks-block-height (get lock-end-block stake-data))
            (some (calculate-penalty (get amount stake-data)))
            (some u0)
        )
        none
    )
)

;; Get total staked across all users
(define-read-only (get-total-staked)
    (var-get total-staked)
)

;; Get total penalties collected
(define-read-only (get-total-penalties)
    (var-get total-penalties)
)

;; Check if contract is paused
(define-read-only (is-paused)
    (var-get contract-paused)
)

;; Get lock tier information
(define-read-only (get-lock-tier-info (tier uint))
    (if (is-eq tier u1)
        (some { blocks: LOCK-TIER-1, multiplier: SCORE-MULTIPLIER-TIER-1, description: "1 week" })
        (if (is-eq tier u2)
            (some { blocks: LOCK-TIER-2, multiplier: SCORE-MULTIPLIER-TIER-2, description: "1 month" })
            (if (is-eq tier u3)
                (some { blocks: LOCK-TIER-3, multiplier: SCORE-MULTIPLIER-TIER-3, description: "3 months" })
                (if (is-eq tier u4)
                    (some { blocks: LOCK-TIER-4, multiplier: SCORE-MULTIPLIER-TIER-4, description: "6 months" })
                    (if (is-eq tier u5)
                        (some { blocks: LOCK-TIER-5, multiplier: SCORE-MULTIPLIER-TIER-5, description: "1 year" })
                        none
                    )
                )
            )
        )
    )
)

;; Check if address is authorized oracle
(define-read-only (is-oracle (address principal))
    (default-to false (map-get? authorized-oracles address))
)

;; Get user's staking tier based on current stake
(define-read-only (get-user-tier (user principal))
    (match (map-get? stakes user)
        stake-data
        (let
            (
                (lock-period (get lock-period stake-data))
            )
            (if (<= lock-period LOCK-TIER-1)
                (some u1)
                (if (<= lock-period LOCK-TIER-2)
                    (some u2)
                    (if (<= lock-period LOCK-TIER-3)
                        (some u3)
                        (if (<= lock-period LOCK-TIER-4)
                            (some u4)
                            (some u5)
                        )
                    )
                )
            )
        )
        none
    )
)
