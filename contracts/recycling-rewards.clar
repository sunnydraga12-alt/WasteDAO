;; E-Waste Recycling Rewards Contract
;; This contract manages the recycling reward system for the WasteDAO
;; Users can submit e-waste recycling activities and earn tokens for verified submissions

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u401))
(define-constant ERR-INVALID-AMOUNT (err u402))
(define-constant ERR-INVALID-DEVICE-TYPE (err u403))
(define-constant ERR-SUBMISSION-NOT-FOUND (err u404))
(define-constant ERR-ALREADY-VERIFIED (err u405))
(define-constant ERR-INSUFFICIENT-BALANCE (err u406))
(define-constant ERR-USER-NOT-REGISTERED (err u407))
(define-constant ERR-SUBMISSION-EXPIRED (err u408))
(define-constant ERR-INVALID-PROOF (err u409))

;; Token name and symbol
(define-fungible-token waste-token-economy)

;; Data structures
(define-map users
  { address: principal }
  {
    total-recycled-weight: uint,
    total-tokens-earned: uint,
    recycling-count: uint,
    reputation-score: uint,
    registration-block: uint,
    is-active: bool
  }
)

(define-map recycling-submissions
  { submission-id: uint }
  {
    submitter: principal,
    device-type: (string-ascii 50),
    weight: uint,
    proof-hash: (string-ascii 64),
    submission-block: uint,
    verification-status: (string-ascii 20),
    verifier: (optional principal),
    reward-amount: uint,
    is-processed: bool
  }
)

(define-map device-categories
  { device-type: (string-ascii 50) }
  {
    base-reward-rate: uint,
    weight-multiplier: uint,
    minimum-weight: uint,
    is-active: bool
  }
)

(define-map verifiers
  { address: principal }
  {
    total-verifications: uint,
    successful-verifications: uint,
    is-authorized: bool,
    stake-amount: uint
  }
)

;; Variables
(define-data-var next-submission-id uint u1)
(define-data-var total-supply uint u0)
(define-data-var verification-period uint u144) ;; blocks (approximately 24 hours)
(define-data-var min-verifier-stake uint u1000)
(define-data-var base-reputation-reward uint u10)

;; Initialize device categories
(map-set device-categories
  { device-type: "smartphone" }
  {
    base-reward-rate: u100,
    weight-multiplier: u5,
    minimum-weight: u200,
    is-active: true
  }
)

(map-set device-categories
  { device-type: "laptop" }
  {
    base-reward-rate: u250,
    weight-multiplier: u3,
    minimum-weight: u1500,
    is-active: true
  }
)

(map-set device-categories
  { device-type: "tablet" }
  {
    base-reward-rate: u150,
    weight-multiplier: u4,
    minimum-weight: u500,
    is-active: true
  }
)

(map-set device-categories
  { device-type: "desktop" }
  {
    base-reward-rate: u400,
    weight-multiplier: u2,
    minimum-weight: u5000,
    is-active: true
  }
)

;; Public functions

;; Register a new user in the system
(define-public (register-user)
  (let ((user tx-sender))
    (match (map-get? users { address: user })
      existing-user ERR-NOT-AUTHORIZED
      (begin
        (map-set users
          { address: user }
          {
            total-recycled-weight: u0,
            total-tokens-earned: u0,
            recycling-count: u0,
            reputation-score: u100,
            registration-block: u0,
            is-active: true
          }
        )
        (ok true)
      )
    )
  )
)

;; Submit a recycling activity for verification
(define-public (submit-recycling (device-type (string-ascii 50)) (weight uint) (proof-hash (string-ascii 64)))
  (let (
    (submission-id (var-get next-submission-id))
    (user tx-sender)
  )
    (asserts! (is-user-registered user) ERR-USER-NOT-REGISTERED)
    (asserts! (> weight u0) ERR-INVALID-AMOUNT)
    (asserts! (is-valid-device-type device-type) ERR-INVALID-DEVICE-TYPE)
    (asserts! (>= (len proof-hash) u32) ERR-INVALID-PROOF)
    
    (map-set recycling-submissions
      { submission-id: submission-id }
      {
        submitter: user,
        device-type: device-type,
        weight: weight,
        proof-hash: proof-hash,
        submission-block: u0,
        verification-status: "pending",
        verifier: none,
        reward-amount: u0,
        is-processed: false
      }
    )
    
    (var-set next-submission-id (+ submission-id u1))
    (ok submission-id)
  )
)

;; Verify a recycling submission (only authorized verifiers)
(define-public (verify-submission (submission-id uint) (approved bool))
  (let (
    (verifier tx-sender)
    (submission (unwrap! (map-get? recycling-submissions { submission-id: submission-id }) ERR-SUBMISSION-NOT-FOUND))
  )
    (asserts! (is-authorized-verifier verifier) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get verification-status submission) "pending") ERR-ALREADY-VERIFIED)
    (asserts! (<= (- u0 (get submission-block submission)) (var-get verification-period)) ERR-SUBMISSION-EXPIRED)
    
    (if approved
      (begin
        (try! (process-approved-submission submission-id submission))
        (update-verifier-stats verifier true)
        (map-set recycling-submissions
          { submission-id: submission-id }
          (merge submission {
            verification-status: "approved",
            verifier: (some verifier),
            is-processed: true
          })
        )
      )
      (begin
        (update-verifier-stats verifier false)
        (map-set recycling-submissions
          { submission-id: submission-id }
          (merge submission {
            verification-status: "rejected",
            verifier: (some verifier),
            is-processed: true
          })
        )
      )
    )
    (ok approved)
  )
)

;; Stake tokens to become a verifier
(define-public (become-verifier)
  (let ((user tx-sender))
    (asserts! (is-user-registered user) ERR-USER-NOT-REGISTERED)
    (asserts! (>= (ft-get-balance waste-token-economy user) (var-get min-verifier-stake)) ERR-INSUFFICIENT-BALANCE)
    
    (try! (ft-burn? waste-token-economy (var-get min-verifier-stake) user))
    
    (map-set verifiers
      { address: user }
      {
        total-verifications: u0,
        successful-verifications: u0,
        is-authorized: true,
        stake-amount: (var-get min-verifier-stake)
      }
    )
    (ok true)
  )
)

;; Claim tokens from verified submissions
(define-public (claim-rewards (submission-id uint))
  (let (
    (user tx-sender)
    (submission (unwrap! (map-get? recycling-submissions { submission-id: submission-id }) ERR-SUBMISSION-NOT-FOUND))
  )
    (asserts! (is-eq (get submitter submission) user) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get verification-status submission) "approved") ERR-NOT-AUTHORIZED)
    (asserts! (> (get reward-amount submission) u0) ERR-INVALID-AMOUNT)
    
    (try! (ft-mint? waste-token-economy (get reward-amount submission) user))
    (var-set total-supply (+ (var-get total-supply) (get reward-amount submission)))
    
    (ok (get reward-amount submission))
  )
)

;; Read-only functions

;; Get user profile information
(define-read-only (get-user-profile (user principal))
  (map-get? users { address: user })
)

;; Get submission details
(define-read-only (get-submission (submission-id uint))
  (map-get? recycling-submissions { submission-id: submission-id })
)

;; Get device category information
(define-read-only (get-device-category (device-type (string-ascii 50)))
  (map-get? device-categories { device-type: device-type })
)

;; Get verifier information
(define-read-only (get-verifier-info (verifier principal))
  (map-get? verifiers { address: verifier })
)

;; Check if user is registered
(define-read-only (is-user-registered (user principal))
  (match (map-get? users { address: user })
    user-data (get is-active user-data)
    false
  )
)

;; Check if device type is valid
(define-read-only (is-valid-device-type (device-type (string-ascii 50)))
  (match (map-get? device-categories { device-type: device-type })
    category (get is-active category)
    false
  )
)

;; Check if user is authorized verifier
(define-read-only (is-authorized-verifier (verifier principal))
  (match (map-get? verifiers { address: verifier })
    verifier-data (get is-authorized verifier-data)
    false
  )
)

;; Get total token supply
(define-read-only (get-total-supply)
  (var-get total-supply)
)

;; Get token balance for user
(define-read-only (get-balance (user principal))
  (ft-get-balance waste-token-economy user)
)

;; Private functions

;; Process approved recycling submission
(define-private (process-approved-submission (submission-id uint) (submission { submitter: principal, device-type: (string-ascii 50), weight: uint, proof-hash: (string-ascii 64), submission-block: uint, verification-status: (string-ascii 20), verifier: (optional principal), reward-amount: uint, is-processed: bool }))
  (let (
    (submitter (get submitter submission))
    (device-type (get device-type submission))
    (weight (get weight submission))
    (category (unwrap! (map-get? device-categories { device-type: device-type }) ERR-INVALID-DEVICE-TYPE))
    (reward-amount (calculate-reward weight category))
    (user-data (unwrap! (map-get? users { address: submitter }) ERR-USER-NOT-REGISTERED))
  )
    ;; Update user statistics
    (map-set users
      { address: submitter }
      {
        total-recycled-weight: (+ (get total-recycled-weight user-data) weight),
        total-tokens-earned: (+ (get total-tokens-earned user-data) reward-amount),
        recycling-count: (+ (get recycling-count user-data) u1),
        reputation-score: (+ (get reputation-score user-data) (var-get base-reputation-reward)),
        registration-block: (get registration-block user-data),
        is-active: (get is-active user-data)
      }
    )
    
    ;; Update submission with reward amount
    (map-set recycling-submissions
      { submission-id: submission-id }
      (merge submission { reward-amount: reward-amount })
    )
    
    (ok true)
  )
)

;; Calculate reward based on weight and device category
(define-private (calculate-reward (weight uint) (category { base-reward-rate: uint, weight-multiplier: uint, minimum-weight: uint, is-active: bool }))
  (if (>= weight (get minimum-weight category))
    (+ (get base-reward-rate category) (* weight (get weight-multiplier category)))
    u0
  )
)

;; Update verifier statistics
(define-private (update-verifier-stats (verifier principal) (success bool))
  (match (map-get? verifiers { address: verifier })
    verifier-data
    (begin
      (map-set verifiers
        { address: verifier }
        {
          total-verifications: (+ (get total-verifications verifier-data) u1),
          successful-verifications: (if success (+ (get successful-verifications verifier-data) u1) (get successful-verifications verifier-data)),
          is-authorized: (get is-authorized verifier-data),
          stake-amount: (get stake-amount verifier-data)
        }
      )
      true
    )
    false
  )
)


