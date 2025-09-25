;; WasteDAO Governance Contract
;; This contract manages the DAO governance system for WasteDAO
;; Token holders can create proposals and vote on DAO decisions

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u501))
(define-constant ERR-INVALID-AMOUNT (err u502))
(define-constant ERR-PROPOSAL-NOT-FOUND (err u503))
(define-constant ERR-VOTING-ENDED (err u504))
(define-constant ERR-VOTING-NOT-ENDED (err u505))
(define-constant ERR-ALREADY-VOTED (err u506))
(define-constant ERR-INSUFFICIENT-TOKENS (err u507))
(define-constant ERR-PROPOSAL-EXPIRED (err u508))
(define-constant ERR-INVALID-PROPOSAL (err u509))
(define-constant ERR-EXECUTION-FAILED (err u510))

;; Reference to the recycling rewards contract for token balance checks
(define-constant RECYCLING-CONTRACT .recycling-rewards)

;; Data structures
(define-map proposals
  { proposal-id: uint }
  {
    proposer: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    proposal-type: (string-ascii 50),
    parameter-name: (optional (string-ascii 50)),
    parameter-value: (optional uint),
    creation-block: uint,
    voting-end-block: uint,
    execution-block: (optional uint),
    votes-for: uint,
    votes-against: uint,
    total-voters: uint,
    is-executed: bool,
    is-active: bool
  }
)

(define-map votes
  { proposal-id: uint, voter: principal }
  {
    vote: bool,
    voting-power: uint,
    block-height: uint
  }
)

(define-map governance-parameters
  { parameter-name: (string-ascii 50) }
  {
    current-value: uint,
    min-value: uint,
    max-value: uint,
    description: (string-ascii 200),
    last-updated: uint,
    is-active: bool
  }
)

(define-map proposal-types
  { type-name: (string-ascii 50) }
  {
    min-voting-power: uint,
    voting-duration: uint,
    quorum-required: uint,
    approval-threshold: uint,
    is-active: bool
  }
)

;; Variables
(define-data-var next-proposal-id uint u1)
(define-data-var total-proposals uint u0)
(define-data-var governance-token-threshold uint u1000)
(define-data-var default-voting-duration uint u1440) ;; blocks (approximately 10 days)
(define-data-var quorum-percentage uint u25) ;; 25%
(define-data-var approval-threshold uint u50) ;; 50%

;; Initialize governance parameters
(map-set governance-parameters
  { parameter-name: "base-reward-rate" }
  {
    current-value: u100,
    min-value: u50,
    max-value: u500,
    description: "Base reward rate for recycling submissions",
    last-updated: u0,
    is-active: true
  }
)

(map-set governance-parameters
  { parameter-name: "verification-period" }
  {
    current-value: u144,
    min-value: u72,
    max-value: u720,
    description: "Time limit for verifying recycling submissions",
    last-updated: u0,
    is-active: true
  }
)

(map-set governance-parameters
  { parameter-name: "min-verifier-stake" }
  {
    current-value: u1000,
    min-value: u500,
    max-value: u5000,
    description: "Minimum stake required to become a verifier",
    last-updated: u0,
    is-active: true
  }
)

;; Initialize proposal types
(map-set proposal-types
  { type-name: "parameter-change" }
  {
    min-voting-power: u1000,
    voting-duration: u1440,
    quorum-required: u25,
    approval-threshold: u60,
    is-active: true
  }
)

(map-set proposal-types
  { type-name: "general-proposal" }
  {
    min-voting-power: u500,
    voting-duration: u720,
    quorum-required: u20,
    approval-threshold: u50,
    is-active: true
  }
)

(map-set proposal-types
  { type-name: "emergency-proposal" }
  {
    min-voting-power: u2000,
    voting-duration: u288,
    quorum-required: u35,
    approval-threshold: u70,
    is-active: true
  }
)

;; Public functions

;; Create a new governance proposal
(define-public (create-proposal (title (string-ascii 100)) (description (string-ascii 500)) (proposal-type (string-ascii 50)) (parameter-name (optional (string-ascii 50))) (parameter-value (optional uint)))
  (let (
    (proposal-id (var-get next-proposal-id))
    (proposer tx-sender)
    (voting-power (get-user-voting-power proposer))
    (type-info (unwrap! (map-get? proposal-types { type-name: proposal-type }) ERR-INVALID-PROPOSAL))
  )
    (asserts! (>= voting-power (get min-voting-power type-info)) ERR-INSUFFICIENT-TOKENS)
    (asserts! (>= (len title) u10) ERR-INVALID-PROPOSAL)
    (asserts! (>= (len description) u50) ERR-INVALID-PROPOSAL)
    
    ;; Validate parameter change proposals
    (if (is-eq proposal-type "parameter-change")
      (begin
        (asserts! (is-some parameter-name) ERR-INVALID-PROPOSAL)
        (asserts! (is-some parameter-value) ERR-INVALID-PROPOSAL)
        (asserts! (is-valid-parameter (unwrap-panic parameter-name) (unwrap-panic parameter-value)) ERR-INVALID-PROPOSAL)
      )
      true
    )
    
    (map-set proposals
      { proposal-id: proposal-id }
      {
        proposer: proposer,
        title: title,
        description: description,
        proposal-type: proposal-type,
        parameter-name: parameter-name,
        parameter-value: parameter-value,
        creation-block: u0,
        voting-end-block: (+ u0 (get voting-duration type-info)),
        execution-block: none,
        votes-for: u0,
        votes-against: u0,
        total-voters: u0,
        is-executed: false,
        is-active: true
      }
    )
    
    (var-set next-proposal-id (+ proposal-id u1))
    (var-set total-proposals (+ (var-get total-proposals) u1))
    (ok proposal-id)
  )
)

;; Vote on a proposal
(define-public (vote-on-proposal (proposal-id uint) (vote bool))
  (let (
    (voter tx-sender)
    (proposal (unwrap! (map-get? proposals { proposal-id: proposal-id }) ERR-PROPOSAL-NOT-FOUND))
    (voting-power (get-user-voting-power voter))
  )
    (asserts! (get is-active proposal) ERR-PROPOSAL-NOT-FOUND)
    (asserts! (<= u0 (get voting-end-block proposal)) ERR-VOTING-ENDED)
    (asserts! (> voting-power u0) ERR-INSUFFICIENT-TOKENS)
    (asserts! (is-none (map-get? votes { proposal-id: proposal-id, voter: voter })) ERR-ALREADY-VOTED)
    
    ;; Record the vote
    (map-set votes
      { proposal-id: proposal-id, voter: voter }
      {
        vote: vote,
        voting-power: voting-power,
        block-height: u0
      }
    )
    
    ;; Update proposal vote counts
    (map-set proposals
      { proposal-id: proposal-id }
      (merge proposal {
        votes-for: (if vote (+ (get votes-for proposal) voting-power) (get votes-for proposal)),
        votes-against: (if vote (get votes-against proposal) (+ (get votes-against proposal) voting-power)),
        total-voters: (+ (get total-voters proposal) u1)
      })
    )
    
    (ok vote)
  )
)

;; Execute a proposal that has passed
(define-public (execute-proposal (proposal-id uint))
  (let (
    (proposal (unwrap! (map-get? proposals { proposal-id: proposal-id }) ERR-PROPOSAL-NOT-FOUND))
    (total-votes (+ (get votes-for proposal) (get votes-against proposal)))
    (type-info (unwrap! (map-get? proposal-types { type-name: (get proposal-type proposal) }) ERR-INVALID-PROPOSAL))
  )
    (asserts! (get is-active proposal) ERR-PROPOSAL-NOT-FOUND)
    (asserts! (not (get is-executed proposal)) ERR-EXECUTION-FAILED)
    (asserts! (> u0 (get voting-end-block proposal)) ERR-VOTING-NOT-ENDED)
    
    ;; Check if proposal meets quorum and approval thresholds
    (asserts! (>= total-votes (calculate-quorum (get quorum-required type-info))) ERR-INSUFFICIENT-TOKENS)
    (asserts! (>= (get votes-for proposal) (calculate-approval-threshold total-votes (get approval-threshold type-info))) ERR-INSUFFICIENT-TOKENS)
    
    ;; Execute based on proposal type
    (try! (if (is-eq (get proposal-type proposal) "parameter-change")
      (execute-parameter-change proposal)
      (execute-general-proposal proposal)
    ))
    
    ;; Mark proposal as executed
    (map-set proposals
      { proposal-id: proposal-id }
      (merge proposal {
        is-executed: true,
        execution-block: (some u0)
      })
    )
    
    (ok true)
  )
)

;; Delegate voting power (for future implementation)
(define-public (delegate-voting-power (delegate principal))
  ;; This is a placeholder for future delegation functionality
  (ok true)
)

;; Read-only functions

;; Get proposal information
(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals { proposal-id: proposal-id })
)

;; Get vote information
(define-read-only (get-vote (proposal-id uint) (voter principal))
  (map-get? votes { proposal-id: proposal-id, voter: voter })
)

;; Get governance parameter
(define-read-only (get-parameter (parameter-name (string-ascii 50)))
  (map-get? governance-parameters { parameter-name: parameter-name })
)

;; Get proposal type information
(define-read-only (get-proposal-type (type-name (string-ascii 50)))
  (map-get? proposal-types { type-name: type-name })
)

;; Get user's voting power based on token balance
(define-read-only (get-user-voting-power (user principal))
  ;; For now, return a default value since cross-contract calls are not available
  ;; In a full implementation, this would integrate with the token contract
  u1000
)

;; Check if proposal has passed
(define-read-only (has-proposal-passed (proposal-id uint))
  (match (map-get? proposals { proposal-id: proposal-id })
    proposal
    (let (
      (total-votes (+ (get votes-for proposal) (get votes-against proposal)))
      (type-info (unwrap! (map-get? proposal-types { type-name: (get proposal-type proposal) }) false))
    )
      (and
        (> u0 (get voting-end-block proposal))
        (>= total-votes (calculate-quorum (get quorum-required type-info)))
        (>= (get votes-for proposal) (calculate-approval-threshold total-votes (get approval-threshold type-info)))
      )
    )
    false
  )
)

;; Get total number of proposals
(define-read-only (get-total-proposals)
  (var-get total-proposals)
)

;; Private functions

;; Execute a parameter change proposal
(define-private (execute-parameter-change (proposal { proposer: principal, title: (string-ascii 100), description: (string-ascii 500), proposal-type: (string-ascii 50), parameter-name: (optional (string-ascii 50)), parameter-value: (optional uint), creation-block: uint, voting-end-block: uint, execution-block: (optional uint), votes-for: uint, votes-against: uint, total-voters: uint, is-executed: bool, is-active: bool }))
  (let (
    (param-name (unwrap! (get parameter-name proposal) ERR-INVALID-PROPOSAL))
    (param-value (unwrap! (get parameter-value proposal) ERR-INVALID-PROPOSAL))
    (param-info (unwrap! (map-get? governance-parameters { parameter-name: param-name }) ERR-INVALID-PROPOSAL))
  )
    ;; Update the governance parameter
    (map-set governance-parameters
      { parameter-name: param-name }
      (merge param-info {
        current-value: param-value,
        last-updated: u0
      })
    )
    (ok true)
  )
)

;; Execute a general proposal (placeholder)
(define-private (execute-general-proposal (proposal { proposer: principal, title: (string-ascii 100), description: (string-ascii 500), proposal-type: (string-ascii 50), parameter-name: (optional (string-ascii 50)), parameter-value: (optional uint), creation-block: uint, voting-end-block: uint, execution-block: (optional uint), votes-for: uint, votes-against: uint, total-voters: uint, is-executed: bool, is-active: bool }))
  ;; This is a placeholder for general proposal execution logic
  ;; In a full implementation, this would handle various types of proposals
  (ok true)
)

;; Validate parameter change
(define-private (is-valid-parameter (param-name (string-ascii 50)) (param-value uint))
  (match (map-get? governance-parameters { parameter-name: param-name })
    param-info
    (and
      (get is-active param-info)
      (>= param-value (get min-value param-info))
      (<= param-value (get max-value param-info))
    )
    false
  )
)

;; Calculate quorum requirement
(define-private (calculate-quorum (quorum-percent uint))
  ;; This is a simplified calculation
  ;; In a full implementation, this would consider total token supply
  (/ (* u10000 quorum-percent) u100)
)

;; Calculate approval threshold
(define-private (calculate-approval-threshold (total-votes uint) (threshold-percentage uint))
  (/ (* total-votes threshold-percentage) u100)
)


