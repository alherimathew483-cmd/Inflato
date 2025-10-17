;; Inflato DAO Governance Contract
;; Democratic governance system for inflation hedging fund management

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-member (err u101))
(define-constant err-already-member (err u102))
(define-constant err-proposal-not-found (err u103))
(define-constant err-voting-ended (err u104))
(define-constant err-voting-active (err u105))
(define-constant err-already-voted (err u106))
(define-constant err-insufficient-threshold (err u107))
(define-constant err-quorum-not-met (err u108))
(define-constant err-proposal-not-passed (err u109))
(define-constant err-already-executed (err u110))
(define-constant err-execution-delay-not-met (err u111))
(define-constant err-invalid-input (err u112))

;; Governance parameters
(define-constant proposal-threshold u1) ;; Minimum members to create proposal
(define-constant voting-period u1440) ;; Voting period in blocks (~10 days)
(define-constant quorum-percentage u25) ;; Minimum 25% member participation
(define-constant execution-delay u144) ;; 1 day delay before execution
(define-constant min-contribution u1000000) ;; 1 STX minimum contribution

;; Data variables
(define-data-var next-proposal-id uint u1)
(define-data-var total-members uint u0)
(define-data-var governance-paused bool false)
(define-data-var treasury-balance uint u0)

;; Data structures

;; DAO member information
(define-map members
  principal
  {
    joined-at: uint,
    total-contributed: uint,
    voting-power: uint,
    proposals-created: uint,
    votes-cast: uint,
    is-active: bool
  }
)

;; Governance proposals
(define-map proposals
  uint
  {
    proposer: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    proposal-type: uint, ;; 1=investment, 2=strategy, 3=fee, 4=governance
    created-at: uint,
    voting-end: uint,
    votes-for: uint,
    votes-against: uint,
    total-voters: uint,
    executed: bool,
    execution-time: uint,
    status: uint ;; 1=active, 2=passed, 3=rejected, 4=executed
  }
)

;; Vote tracking
(define-map votes
  {proposal-id: uint, voter: principal}
  {vote: bool, timestamp: uint, voting-power: uint}
)

;; Member contribution history
(define-map contributions
  {member: principal, contribution-id: uint}
  {amount: uint, timestamp: uint, transaction-type: uint}
)

;; Read-only functions

;; Get member information
(define-read-only (get-member (member principal))
  (map-get? members member)
)

;; Check if user is a member
(define-read-only (is-member (user principal))
  (match (map-get? members user)
    member-info (get is-active member-info)
    false
  )
)

;; Get proposal information
(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals proposal-id)
)

;; Get vote information
(define-read-only (get-vote (proposal-id uint) (voter principal))
  (map-get? votes {proposal-id: proposal-id, voter: voter})
)

;; Get next proposal ID
(define-read-only (get-next-proposal-id)
  (var-get next-proposal-id)
)

;; Get total members
(define-read-only (get-total-members)
  (var-get total-members)
)

;; Check if governance is paused
(define-read-only (is-governance-paused)
  (var-get governance-paused)
)

;; Get treasury balance
(define-read-only (get-treasury-balance)
  (var-get treasury-balance)
)

;; Calculate voting power based on contribution and participation
(define-read-only (calculate-voting-power (member principal))
  (match (map-get? members member)
    member-info
    (let 
      (
        (base-power u100)
        (contribution-bonus (/ (get total-contributed member-info) u1000000))
        (participation-bonus (* (get votes-cast member-info) u10))
      )
      (+ base-power (+ contribution-bonus participation-bonus))
    )
    u0
  )
)

;; Check if proposal has met quorum
(define-read-only (check-quorum (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal
    (let 
      (
        (total-members-count (var-get total-members))
        (required-voters (/ (* total-members-count quorum-percentage) u100))
        (actual-voters (get total-voters proposal))
      )
      (>= actual-voters required-voters)
    )
    false
  )
)

;; Check if proposal passed
(define-read-only (proposal-passed (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal
    (> (get votes-for proposal) (get votes-against proposal))
    false
  )
)

;; Get governance statistics
(define-read-only (get-governance-stats)
  {
    total-members: (var-get total-members),
    total-proposals: (- (var-get next-proposal-id) u1),
    treasury-balance: (var-get treasury-balance),
    governance-paused: (var-get governance-paused)
  }
)

;; Public functions

;; Join the DAO as a member
(define-public (join-dao)
  (let 
    (
      (caller tx-sender)
      (current-block stacks-block-height)
    )
    ;; Check if governance is paused
    (asserts! (not (var-get governance-paused)) err-invalid-input)
    ;; Check if already a member
    (asserts! (is-none (map-get? members caller)) err-already-member)
    ;; Register the new member
    (map-set members caller {
      joined-at: current-block,
      total-contributed: u0,
      voting-power: u100, ;; Base voting power
      proposals-created: u0,
      votes-cast: u0,
      is-active: true
    })
    ;; Update total members count
    (var-set total-members (+ (var-get total-members) u1))
    ;; Print membership event
    (print {action: "member-joined", member: caller, block: current-block})
    (ok true)
  )
)

;; Create a new governance proposal
(define-public (create-proposal (title (string-ascii 100)) (description (string-ascii 500)) (proposal-type uint))
  (let 
    (
      (caller tx-sender)
      (proposal-id (var-get next-proposal-id))
      (current-block stacks-block-height)
      (voting-end-block (+ current-block voting-period))
    )
    ;; Check if governance is paused
    (asserts! (not (var-get governance-paused)) err-invalid-input)
    ;; Check if caller is a member
    (asserts! (is-member caller) err-not-member)
    ;; Validate proposal type
    (asserts! (and (>= proposal-type u1) (<= proposal-type u4)) err-invalid-input)
    ;; Validate input lengths
    (asserts! (and (> (len title) u0) (> (len description) u0)) err-invalid-input)
    ;; Create the proposal
    (map-set proposals proposal-id {
      proposer: caller,
      title: title,
      description: description,
      proposal-type: proposal-type,
      created-at: current-block,
      voting-end: voting-end-block,
      votes-for: u0,
      votes-against: u0,
      total-voters: u0,
      executed: false,
      execution-time: u0,
      status: u1 ;; active
    })
    ;; Update next proposal ID
    (var-set next-proposal-id (+ proposal-id u1))
    ;; Update proposer's stats
    (match (map-get? members caller)
      member-info
      (map-set members caller (merge member-info {
        proposals-created: (+ (get proposals-created member-info) u1)
      }))
      false ;; Should not happen since we checked is-member
    )
    ;; Print proposal event
    (print {action: "proposal-created", proposal-id: proposal-id, proposer: caller, type: proposal-type})
    (ok proposal-id)
  )
)

;; Vote on a proposal
(define-public (vote-on-proposal (proposal-id uint) (vote bool))
  (let 
    (
      (caller tx-sender)
      (current-block stacks-block-height)
    )
    ;; Check if governance is paused
    (asserts! (not (var-get governance-paused)) err-invalid-input)
    ;; Check if caller is a member
    (asserts! (is-member caller) err-not-member)
    ;; Get proposal information
    (match (map-get? proposals proposal-id)
      proposal
      (begin
        ;; Check if voting is still active
        (asserts! (< current-block (get voting-end proposal)) err-voting-ended)
        ;; Check if already voted
        (asserts! (is-none (map-get? votes {proposal-id: proposal-id, voter: caller})) err-already-voted)
        ;; Get voter's voting power
        (let ((voting-power (calculate-voting-power caller)))
          ;; Record the vote
          (map-set votes {proposal-id: proposal-id, voter: caller} {
            vote: vote,
            timestamp: current-block,
            voting-power: voting-power
          })
          ;; Update proposal vote counts
          (let 
            (
              (new-votes-for (if vote (+ (get votes-for proposal) voting-power) (get votes-for proposal)))
              (new-votes-against (if vote (get votes-against proposal) (+ (get votes-against proposal) voting-power)))
              (new-total-voters (+ (get total-voters proposal) u1))
            )
            (map-set proposals proposal-id (merge proposal {
              votes-for: new-votes-for,
              votes-against: new-votes-against,
              total-voters: new-total-voters
            }))
          )
          ;; Update voter's stats
          (match (map-get? members caller)
            member-info
            (map-set members caller (merge member-info {
              votes-cast: (+ (get votes-cast member-info) u1),
              voting-power: voting-power
            }))
            false
          )
          ;; Print vote event
          (print {action: "vote-cast", proposal-id: proposal-id, voter: caller, vote: vote, power: voting-power})
          (ok true)
        )
      )
      err-proposal-not-found
    )
  )
)

;; Finalize proposal after voting period ends
(define-public (finalize-proposal (proposal-id uint))
  (let 
    (
      (current-block stacks-block-height)
    )
    ;; Check if governance is paused
    (asserts! (not (var-get governance-paused)) err-invalid-input)
    ;; Get proposal information
    (match (map-get? proposals proposal-id)
      proposal
      (begin
        ;; Check if voting period has ended
        (asserts! (>= current-block (get voting-end proposal)) err-voting-active)
        ;; Check if not already finalized
        (asserts! (is-eq (get status proposal) u1) err-already-executed)
        ;; Check quorum
        (let ((quorum-met (check-quorum proposal-id)))
          (let ((passed (and quorum-met (proposal-passed proposal-id))))
            ;; Update proposal status
            (map-set proposals proposal-id (merge proposal {
              status: (if passed u2 u3), ;; 2=passed, 3=rejected
              execution-time: (if passed (+ current-block execution-delay) u0)
            }))
            ;; Print finalization event
            (print {action: "proposal-finalized", proposal-id: proposal-id, passed: passed, quorum-met: quorum-met})
            (ok passed)
          )
        )
      )
      err-proposal-not-found
    )
  )
)

;; Execute a passed proposal
(define-public (execute-proposal (proposal-id uint))
  (let 
    (
      (current-block stacks-block-height)
    )
    ;; Check if governance is paused
    (asserts! (not (var-get governance-paused)) err-invalid-input)
    ;; Get proposal information
    (match (map-get? proposals proposal-id)
      proposal
      (begin
        ;; Check if proposal passed
        (asserts! (is-eq (get status proposal) u2) err-proposal-not-passed)
        ;; Check if not already executed
        (asserts! (not (get executed proposal)) err-already-executed)
        ;; Check if execution delay has passed
        (asserts! (>= current-block (get execution-time proposal)) err-execution-delay-not-met)
        ;; Mark as executed
        (map-set proposals proposal-id (merge proposal {
          executed: true,
          status: u4 ;; executed
        }))
        ;; Print execution event
        (print {action: "proposal-executed", proposal-id: proposal-id, type: (get proposal-type proposal)})
        (ok true)
      )
      err-proposal-not-found
    )
  )
)

;; Record member contribution to treasury
(define-public (record-contribution (amount uint))
  (let 
    (
      (caller tx-sender)
      (current-block stacks-block-height)
    )
    ;; Check if caller is a member
    (asserts! (is-member caller) err-not-member)
    ;; Check minimum contribution
    (asserts! (>= amount min-contribution) err-insufficient-threshold)
    ;; Update member's contribution total
    (match (map-get? members caller)
      member-info
      (map-set members caller (merge member-info {
        total-contributed: (+ (get total-contributed member-info) amount),
        voting-power: (calculate-voting-power caller)
      }))
      false
    )
    ;; Update treasury balance
    (var-set treasury-balance (+ (var-get treasury-balance) amount))
    ;; Print contribution event
    (print {action: "contribution-recorded", member: caller, amount: amount})
    (ok true)
  )
)

;; Admin functions (only contract owner)

;; Pause/unpause governance
(define-public (set-governance-paused (paused bool))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (var-set governance-paused paused))
  )
)

;; Emergency proposal resolution
(define-public (admin-resolve-proposal (proposal-id uint) (resolution uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (match (map-get? proposals proposal-id)
      proposal
      (begin
        (map-set proposals proposal-id (merge proposal {
          status: resolution,
          executed: true
        }))
        (print {action: "admin-resolved", proposal-id: proposal-id, resolution: resolution})
        (ok true)
      )
      err-proposal-not-found
    )
  )
)

;; title: dao-governance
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

