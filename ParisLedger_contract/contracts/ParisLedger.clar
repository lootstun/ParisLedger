;; ParisLedger
;; Facilitates collaborative climate-policy adoption, emission-reduction target
;; setting, and decarbonization roadmaps on the Stacks blockchain.

;; ---------------------------------------------------------------------------
;; Constants
;; ---------------------------------------------------------------------------

(define-constant CONTRACT-OWNER tx-sender)

;; Error codes
(define-constant ERR-NOT-AUTHORIZED          (err u100))
(define-constant ERR-ALREADY-MEMBER          (err u101))
(define-constant ERR-NOT-MEMBER              (err u102))
(define-constant ERR-POLICY-NOT-FOUND        (err u103))
(define-constant ERR-TARGET-NOT-FOUND        (err u104))
(define-constant ERR-ROADMAP-NOT-FOUND       (err u105))
(define-constant ERR-MILESTONE-NOT-FOUND     (err u106))
(define-constant ERR-ALREADY-VOTED           (err u107))
(define-constant ERR-VOTING-CLOSED           (err u108))
(define-constant ERR-VOTING-STILL-OPEN       (err u109))
(define-constant ERR-INVALID-PARAMS          (err u110))
(define-constant ERR-QUORUM-NOT-MET          (err u111))
(define-constant ERR-POLICY-ACTIVE           (err u112))
(define-constant ERR-ALREADY-RATIFIED        (err u113))
(define-constant ERR-MILESTONE-COMPLETE      (err u114))
(define-constant ERR-INVALID-REDUCTION-PCT   (err u115))

;; Policy status values
(define-constant STATUS-DRAFT      u0)
(define-constant STATUS-VOTING     u1)
(define-constant STATUS-RATIFIED   u2)
(define-constant STATUS-REJECTED   u3)
(define-constant STATUS-ACTIVE     u4)
(define-constant STATUS-ARCHIVED   u5)

;; Milestone status values
(define-constant MILESTONE-PENDING    u0)
(define-constant MILESTONE-COMPLETED  u1)
(define-constant MILESTONE-MISSED     u2)

;; Governance parameters
(define-constant VOTING-PERIOD-BLOCKS     u2016)   ;; ~2 weeks at 10-min blocks
(define-constant QUORUM-THRESHOLD-PCT    u51)      ;; 51% of members must vote
(define-constant APPROVAL-THRESHOLD-PCT  u67)      ;; 67% yes to ratify

;; ---------------------------------------------------------------------------
;; Data Variables
;; ---------------------------------------------------------------------------

(define-data-var member-count          uint u0)
(define-data-var policy-count          uint u0)
(define-data-var target-count          uint u0)
(define-data-var roadmap-count         uint u0)
(define-data-var milestone-count       uint u0)
(define-data-var emission-report-count uint u0)

;; ---------------------------------------------------------------------------
;; Data Maps
;; ---------------------------------------------------------------------------

;; Members: organisations / nation-states participating in the ledger
(define-map members
  { member-id: uint }
  {
    address:      principal,
    name:         (string-ascii 64),
    country-code: (string-ascii 3),    ;; ISO 3166-1 alpha-3
    joined-block: uint,
    is-active:    bool,
    rep-tokens:   uint                 ;; voting weight
  }
)

;; Reverse lookup: principal -> member-id
(define-map principal-to-member
  { address: principal }
  { member-id: uint }
)

;; Climate-policy proposals
(define-map policies
  { policy-id: uint }
  {
    title:            (string-ascii 128),
    description:      (string-ascii 512),
    category:         (string-ascii 32),   ;; e.g. "energy", "transport", "land-use"
    proposer-id:      uint,
    status:           uint,
    created-block:    uint,
    voting-opens:     uint,
    voting-closes:    uint,
    yes-votes:        uint,
    no-votes:         uint,
    abstain-votes:    uint,
    total-rep-voted:  uint,
    linked-target-id: (optional uint)
  }
)

;; Per-member vote record for each policy
(define-map policy-votes
  { policy-id: uint, member-id: uint }
  { vote: (string-ascii 8) }             ;; "yes" | "no" | "abstain"
)

;; Emission-reduction targets
(define-map emission-targets
  { target-id: uint }
  {
    member-id:          uint,
    base-year:          uint,           ;; e.g. 1990 encoded as u1990
    target-year:        uint,           ;; e.g. 2030 encoded as u2030
    reduction-pct:      uint,           ;; 0-100 percent reduction vs base year
    baseline-kt-co2e:   uint,           ;; baseline kilotonnes CO2-equivalent
    target-kt-co2e:     uint,           ;; derived target
    sector:             (string-ascii 32),
    created-block:      uint,
    ratified-block:     (optional uint),
    is-ratified:        bool
  }
)

;; Decarbonization roadmaps
(define-map roadmaps
  { roadmap-id: uint }
  {
    member-id:     uint,
    target-id:     uint,
    title:         (string-ascii 128),
    description:   (string-ascii 512),
    created-block: uint,
    is-active:     bool
  }
)

;; Roadmap milestones
(define-map milestones
  { milestone-id: uint }
  {
    roadmap-id:        uint,
    title:             (string-ascii 128),
    description:       (string-ascii 256),
    due-block:         uint,
    reduction-kt-co2e: uint,            ;; expected reduction by this milestone
    status:            uint,
    completed-block:   (optional uint),
    verified-by:       (optional uint)  ;; member-id of verifier
  }
)

;; Annual emission reports
(define-map emission-reports
  { report-id: uint }
  {
    member-id:       uint,
    reporting-year:  uint,
    actual-kt-co2e:  uint,
    methodology:     (string-ascii 64),
    submitted-block: uint,
    is-verified:     bool,
    verified-by:     (optional uint)
  }
)

;; Roadmap-id -> milestone count helper
(define-map roadmap-milestone-count
  { roadmap-id: uint }
  { count: uint }
)

;; Member -> target count helper
(define-map member-target-count
  { member-id: uint }
  { count: uint }
)

;; Member -> roadmap count helper
(define-map member-roadmap-count
  { member-id: uint }
  { count: uint }
)

;; ---------------------------------------------------------------------------
;; Private Helpers
;; ---------------------------------------------------------------------------

(define-private (is-contract-owner)
  (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (get-member-id-by-principal (addr principal))
  (map-get? principal-to-member { address: addr })
)

(define-private (is-active-member (addr principal))
  (match (get-member-id-by-principal addr)
    entry (match (map-get? members { member-id: (get member-id entry) })
             member-data (get is-active member-data)
             false)
    false)
)

(define-private (caller-member-id)
  (match (get-member-id-by-principal tx-sender)
    entry (some (get member-id entry))
    none)
)

(define-private (compute-target-kt (baseline uint) (reduction-pct uint))
  ;; target = baseline * (100 - pct) / 100
  (/ (* baseline (- u100 reduction-pct)) u100)
)

(define-private (check-quorum (votes-cast uint) (total-members uint))
  (>= (* votes-cast u100) (* total-members QUORUM-THRESHOLD-PCT))
)

(define-private (check-approval (yes-votes uint) (total-voted uint))
  (if (is-eq total-voted u0)
    false
    (>= (* yes-votes u100) (* total-voted APPROVAL-THRESHOLD-PCT)))
)

;; ---------------------------------------------------------------------------
;; Member Management
;; ---------------------------------------------------------------------------

;; Register a new member organisation / nation (admin only)
(define-public (register-member
    (name         (string-ascii 64))
    (country-code (string-ascii 3))
    (rep-tokens   uint))
  (let
    (
      (new-id (+ (var-get member-count) u1))
      (caller tx-sender)
    )
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (get-member-id-by-principal caller)) ERR-ALREADY-MEMBER)
    (asserts! (> rep-tokens u0) ERR-INVALID-PARAMS)
    (asserts! (> (len name) u0) ERR-INVALID-PARAMS)
    (asserts! (is-eq (len country-code) u3) ERR-INVALID-PARAMS)
    (map-set members
      { member-id: new-id }
      {
        address:      caller,
        name:         name,
        country-code: country-code,
        joined-block: stacks-block-height,
        is-active:    true,
        rep-tokens:   rep-tokens
      })
    (map-set principal-to-member { address: caller } { member-id: new-id })
    (var-set member-count new-id)
    (ok new-id)
  )
)

;; Register a member on behalf of a specific principal (admin only)
(define-public (register-member-for
    (addr         principal)
    (name         (string-ascii 64))
    (country-code (string-ascii 3))
    (rep-tokens   uint))
  (let
    (
      (new-id (+ (var-get member-count) u1))
    )
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-none (map-get? principal-to-member { address: addr })) ERR-ALREADY-MEMBER)
    (asserts! (> rep-tokens u0) ERR-INVALID-PARAMS)
    (asserts! (> (len name) u0) ERR-INVALID-PARAMS)
    (asserts! (is-eq (len country-code) u3) ERR-INVALID-PARAMS)
    (map-set members
      { member-id: new-id }
      {
        address:      addr,
        name:         name,
        country-code: country-code,
        joined-block: stacks-block-height,
        is-active:    true,
        rep-tokens:   rep-tokens
      })
    (map-set principal-to-member { address: addr } { member-id: new-id })
    (var-set member-count new-id)
    (ok new-id)
  )
)

;; Deactivate a member (admin only)
(define-public (deactivate-member (member-id uint))
  (let
    (
      (member-data (unwrap! (map-get? members { member-id: member-id }) ERR-NOT-MEMBER))
    )
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (map-set members
      { member-id: member-id }
      (merge member-data { is-active: false }))
    (ok true)
  )
)

;; Update representative token weight (admin only)
(define-public (update-rep-tokens (member-id uint) (new-tokens uint))
  (let
    (
      (member-data (unwrap! (map-get? members { member-id: member-id }) ERR-NOT-MEMBER))
    )
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (> new-tokens u0) ERR-INVALID-PARAMS)
    (map-set members
      { member-id: member-id }
      (merge member-data { rep-tokens: new-tokens }))
    (ok true)
  )
)

;; ---------------------------------------------------------------------------
;; Emission-Reduction Targets
;; ---------------------------------------------------------------------------

;; Submit an emission-reduction target (active members only)
(define-public (submit-target
    (base-year        uint)
    (target-year      uint)
    (reduction-pct    uint)
    (baseline-kt-co2e uint)
    (sector           (string-ascii 32)))
  (let
    (
      (mid-opt (caller-member-id))
      (mid     (unwrap! mid-opt ERR-NOT-MEMBER))
      (new-id  (+ (var-get target-count) u1))
      (tgt-kt  (compute-target-kt baseline-kt-co2e reduction-pct))
      (mc      (default-to { count: u0 }
                 (map-get? member-target-count { member-id: mid })))
    )
    (asserts! (is-active-member tx-sender) ERR-NOT-MEMBER)
    (asserts! (<= reduction-pct u100) ERR-INVALID-REDUCTION-PCT)
    (asserts! (> reduction-pct u0)    ERR-INVALID-REDUCTION-PCT)
    (asserts! (> target-year base-year) ERR-INVALID-PARAMS)
    (asserts! (> baseline-kt-co2e u0)   ERR-INVALID-PARAMS)
    (asserts! (> (len sector) u0)       ERR-INVALID-PARAMS)
    (map-set emission-targets
      { target-id: new-id }
      {
        member-id:          mid,
        base-year:          base-year,
        target-year:        target-year,
        reduction-pct:      reduction-pct,
        baseline-kt-co2e:   baseline-kt-co2e,
        target-kt-co2e:     tgt-kt,
        sector:             sector,
        created-block:      stacks-block-height,
        ratified-block:     none,
        is-ratified:        false
      })
    (var-set target-count new-id)
    (map-set member-target-count
      { member-id: mid }
      { count: (+ (get count mc) u1) })
    (ok new-id)
  )
)

;; Ratify a target (admin confirms after policy vote or direct admin action)
(define-public (ratify-target (target-id uint))
  (let
    (
      (tgt (unwrap! (map-get? emission-targets { target-id: target-id })
                    ERR-TARGET-NOT-FOUND))
    )
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (not (get is-ratified tgt)) ERR-ALREADY-RATIFIED)
    (map-set emission-targets
      { target-id: target-id }
      (merge tgt { is-ratified: true, ratified-block: (some stacks-block-height) }))
    (ok true)
  )
)

;; ---------------------------------------------------------------------------
;; Climate-Policy Proposals
;; ---------------------------------------------------------------------------

;; Propose a new climate policy
(define-public (propose-policy
    (title            (string-ascii 128))
    (description      (string-ascii 512))
    (category         (string-ascii 32))
    (linked-target-id (optional uint)))
  (let
    (
      (mid-opt (caller-member-id))
      (mid     (unwrap! mid-opt ERR-NOT-MEMBER))
      (new-id  (+ (var-get policy-count) u1))
    )
    (asserts! (is-active-member tx-sender) ERR-NOT-MEMBER)
    (asserts! (> (len title) u0)    ERR-INVALID-PARAMS)
    (asserts! (> (len category) u0) ERR-INVALID-PARAMS)
    ;; Validate linked target if provided
    (match linked-target-id
      tid (asserts!
            (is-some (map-get? emission-targets { target-id: tid }))
            ERR-TARGET-NOT-FOUND)
      true)
    (map-set policies
      { policy-id: new-id }
      {
        title:            title,
        description:      description,
        category:         category,
        proposer-id:      mid,
        status:           STATUS-DRAFT,
        created-block:    stacks-block-height,
        voting-opens:     u0,
        voting-closes:    u0,
        yes-votes:        u0,
        no-votes:         u0,
        abstain-votes:    u0,
        total-rep-voted:  u0,
        linked-target-id: linked-target-id
      })
    (var-set policy-count new-id)
    (ok new-id)
  )
)

;; Open a policy for voting (admin or proposer)
(define-public (open-policy-vote (policy-id uint))
  (let
    (
      (pol     (unwrap! (map-get? policies { policy-id: policy-id }) ERR-POLICY-NOT-FOUND))
      (mid-opt (caller-member-id))
      (mid     (unwrap! mid-opt ERR-NOT-MEMBER))
    )
    (asserts! (or (is-contract-owner)
                  (is-eq mid (get proposer-id pol)))
              ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status pol) STATUS-DRAFT) ERR-VOTING-STILL-OPEN)
    (map-set policies
      { policy-id: policy-id }
      (merge pol {
        status:        STATUS-VOTING,
        voting-opens:  stacks-block-height,
        voting-closes: (+ stacks-block-height VOTING-PERIOD-BLOCKS)
      }))
    (ok true)
  )
)

;; Cast a vote on a policy
(define-public (vote-on-policy
    (policy-id uint)
    (vote      (string-ascii 8)))
  (let
    (
      (pol     (unwrap! (map-get? policies { policy-id: policy-id }) ERR-POLICY-NOT-FOUND))
      (mid-opt (caller-member-id))
      (mid     (unwrap! mid-opt ERR-NOT-MEMBER))
      (mem     (unwrap! (map-get? members { member-id: mid }) ERR-NOT-MEMBER))
      (rep     (get rep-tokens mem))
    )
    (asserts! (is-active-member tx-sender) ERR-NOT-MEMBER)
    (asserts! (is-eq (get status pol) STATUS-VOTING)           ERR-VOTING-CLOSED)
    (asserts! (<= stacks-block-height (get voting-closes pol)) ERR-VOTING-CLOSED)
    (asserts! (is-none (map-get? policy-votes { policy-id: policy-id, member-id: mid }))
              ERR-ALREADY-VOTED)
    (asserts! (or (is-eq vote "yes")
                  (is-eq vote "no")
                  (is-eq vote "abstain"))
              ERR-INVALID-PARAMS)
    ;; Record vote
    (map-set policy-votes { policy-id: policy-id, member-id: mid } { vote: vote })
    ;; Tally weighted votes
    (map-set policies
      { policy-id: policy-id }
      (merge pol {
        yes-votes:       (if (is-eq vote "yes")
                           (+ (get yes-votes pol) rep) (get yes-votes pol)),
        no-votes:        (if (is-eq vote "no")
                           (+ (get no-votes pol) rep) (get no-votes pol)),
        abstain-votes:   (if (is-eq vote "abstain")
                           (+ (get abstain-votes pol) rep) (get abstain-votes pol)),
        total-rep-voted: (+ (get total-rep-voted pol) rep)
      }))
    (ok true)
  )
)

;; Finalize a policy after voting period ends
(define-public (finalize-policy-vote (policy-id uint))
  (let
    (
      (pol         (unwrap! (map-get? policies { policy-id: policy-id }) ERR-POLICY-NOT-FOUND))
      (total-mem   (var-get member-count))
      (total-voted (get total-rep-voted pol))
      (yes-v       (get yes-votes pol))
      (quorum-ok   (check-quorum
                     (+ (+ (get yes-votes pol) (get no-votes pol))
                        (get abstain-votes pol))
                     total-mem))
      (approved    (check-approval yes-v total-voted))
    )
    (asserts! (is-eq (get status pol) STATUS-VOTING)          ERR-VOTING-CLOSED)
    (asserts! (> stacks-block-height (get voting-closes pol)) ERR-VOTING-STILL-OPEN)
    (asserts! quorum-ok ERR-QUORUM-NOT-MET)
    (map-set policies
      { policy-id: policy-id }
      (merge pol {
        status: (if approved STATUS-RATIFIED STATUS-REJECTED)
      }))
    (ok approved)
  )
)

;; Activate a ratified policy (admin only)
(define-public (activate-policy (policy-id uint))
  (let
    (
      (pol (unwrap! (map-get? policies { policy-id: policy-id }) ERR-POLICY-NOT-FOUND))
    )
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status pol) STATUS-RATIFIED) ERR-POLICY-NOT-FOUND)
    (map-set policies
      { policy-id: policy-id }
      (merge pol { status: STATUS-ACTIVE }))
    (ok true)
  )
)

;; Archive a policy (admin only)
(define-public (archive-policy (policy-id uint))
  (let
    (
      (pol (unwrap! (map-get? policies { policy-id: policy-id }) ERR-POLICY-NOT-FOUND))
    )
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (map-set policies
      { policy-id: policy-id }
      (merge pol { status: STATUS-ARCHIVED }))
    (ok true)
  )
)

;; ---------------------------------------------------------------------------
;; Decarbonization Roadmaps
;; ---------------------------------------------------------------------------

;; Create a decarbonization roadmap linked to a ratified target
(define-public (create-roadmap
    (target-id   uint)
    (title       (string-ascii 128))
    (description (string-ascii 512)))
  (let
    (
      (mid-opt (caller-member-id))
      (mid     (unwrap! mid-opt ERR-NOT-MEMBER))
      (tgt     (unwrap! (map-get? emission-targets { target-id: target-id })
                        ERR-TARGET-NOT-FOUND))
      (new-id  (+ (var-get roadmap-count) u1))
      (rc      (default-to { count: u0 }
                 (map-get? member-roadmap-count { member-id: mid })))
    )
    (asserts! (is-active-member tx-sender) ERR-NOT-MEMBER)
    (asserts! (is-eq mid (get member-id tgt)) ERR-NOT-AUTHORIZED)
    ;; Roadmap must reference a ratified target
    (asserts! (get is-ratified tgt) ERR-TARGET-NOT-FOUND)
    (asserts! (> (len title) u0) ERR-INVALID-PARAMS)
    (map-set roadmaps
      { roadmap-id: new-id }
      {
        member-id:     mid,
        target-id:     target-id,
        title:         title,
        description:   description,
        created-block: stacks-block-height,
        is-active:     true
      })
    (var-set roadmap-count new-id)
    (map-set roadmap-milestone-count { roadmap-id: new-id } { count: u0 })
    (map-set member-roadmap-count
      { member-id: mid }
      { count: (+ (get count rc) u1) })
    (ok new-id)
  )
)

;; Add a milestone to a roadmap
(define-public (add-milestone
    (roadmap-id        uint)
    (title             (string-ascii 128))
    (description       (string-ascii 256))
    (due-block         uint)
    (reduction-kt-co2e uint))
  (let
    (
      (mid-opt (caller-member-id))
      (mid     (unwrap! mid-opt ERR-NOT-MEMBER))
      (rm      (unwrap! (map-get? roadmaps { roadmap-id: roadmap-id })
                        ERR-ROADMAP-NOT-FOUND))
      (new-id  (+ (var-get milestone-count) u1))
      (rmc     (default-to { count: u0 }
                 (map-get? roadmap-milestone-count { roadmap-id: roadmap-id })))
    )
    (asserts! (is-active-member tx-sender) ERR-NOT-MEMBER)
    (asserts! (is-eq mid (get member-id rm)) ERR-NOT-AUTHORIZED)
    (asserts! (get is-active rm)             ERR-ROADMAP-NOT-FOUND)
    (asserts! (> due-block stacks-block-height) ERR-INVALID-PARAMS)
    (asserts! (> (len title) u0)               ERR-INVALID-PARAMS)
    (asserts! (> reduction-kt-co2e u0)         ERR-INVALID-PARAMS)
    (map-set milestones
      { milestone-id: new-id }
      {
        roadmap-id:        roadmap-id,
        title:             title,
        description:       description,
        due-block:         due-block,
        reduction-kt-co2e: reduction-kt-co2e,
        status:            MILESTONE-PENDING,
        completed-block:   none,
        verified-by:       none
      })
    (var-set milestone-count new-id)
    (map-set roadmap-milestone-count
      { roadmap-id: roadmap-id }
      { count: (+ (get count rmc) u1) })
    (ok new-id)
  )
)

;; Mark a milestone as completed (self-reported by roadmap owner)
(define-public (complete-milestone (milestone-id uint))
  (let
    (
      (mid-opt (caller-member-id))
      (mid     (unwrap! mid-opt ERR-NOT-MEMBER))
      (ms      (unwrap! (map-get? milestones { milestone-id: milestone-id })
                        ERR-MILESTONE-NOT-FOUND))
      (rm      (unwrap! (map-get? roadmaps { roadmap-id: (get roadmap-id ms) })
                        ERR-ROADMAP-NOT-FOUND))
    )
    (asserts! (is-active-member tx-sender) ERR-NOT-MEMBER)
    (asserts! (is-eq mid (get member-id rm)) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status ms) MILESTONE-PENDING) ERR-MILESTONE-COMPLETE)
    (map-set milestones
      { milestone-id: milestone-id }
      (merge ms {
        status:          MILESTONE-COMPLETED,
        completed-block: (some stacks-block-height)
      }))
    (ok true)
  )
)

;; Verify a completed milestone (a different active member acts as auditor)
(define-public (verify-milestone (milestone-id uint))
  (let
    (
      (mid-opt (caller-member-id))
      (mid     (unwrap! mid-opt ERR-NOT-MEMBER))
      (ms      (unwrap! (map-get? milestones { milestone-id: milestone-id })
                        ERR-MILESTONE-NOT-FOUND))
      (rm      (unwrap! (map-get? roadmaps { roadmap-id: (get roadmap-id ms) })
                        ERR-ROADMAP-NOT-FOUND))
    )
    (asserts! (is-active-member tx-sender) ERR-NOT-MEMBER)
    ;; Verifier must be a different member from the roadmap owner
    (asserts! (not (is-eq mid (get member-id rm))) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status ms) MILESTONE-COMPLETED) ERR-MILESTONE-NOT-FOUND)
    (map-set milestones
      { milestone-id: milestone-id }
      (merge ms { verified-by: (some mid) }))
    (ok true)
  )
)

;; Flag a milestone as missed (admin only, after due-block has passed)
(define-public (flag-milestone-missed (milestone-id uint))
  (let
    (
      (ms (unwrap! (map-get? milestones { milestone-id: milestone-id })
                   ERR-MILESTONE-NOT-FOUND))
    )
    (asserts! (is-contract-owner) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status ms) MILESTONE-PENDING) ERR-MILESTONE-COMPLETE)
    (asserts! (> stacks-block-height (get due-block ms)) ERR-INVALID-PARAMS)
    (map-set milestones
      { milestone-id: milestone-id }
      (merge ms { status: MILESTONE-MISSED }))
    (ok true)
  )
)

;; Deactivate a roadmap (admin or roadmap owner)
(define-public (deactivate-roadmap (roadmap-id uint))
  (let
    (
      (mid-opt (caller-member-id))
      (mid     (unwrap! mid-opt ERR-NOT-MEMBER))
      (rm      (unwrap! (map-get? roadmaps { roadmap-id: roadmap-id })
                        ERR-ROADMAP-NOT-FOUND))
    )
    (asserts! (or (is-contract-owner)
                  (is-eq mid (get member-id rm)))
              ERR-NOT-AUTHORIZED)
    (map-set roadmaps
      { roadmap-id: roadmap-id }
      (merge rm { is-active: false }))
    (ok true)
  )
)

;; ---------------------------------------------------------------------------
;; Emission Reporting
;; ---------------------------------------------------------------------------

;; Submit an annual emission report
(define-public (submit-emission-report
    (reporting-year uint)
    (actual-kt-co2e uint)
    (methodology    (string-ascii 64)))
  (let
    (
      (mid-opt (caller-member-id))
      (mid     (unwrap! mid-opt ERR-NOT-MEMBER))
      (new-id  (+ (var-get emission-report-count) u1))
    )
    (asserts! (is-active-member tx-sender) ERR-NOT-MEMBER)
    (asserts! (> (len methodology) u0) ERR-INVALID-PARAMS)
    (asserts! (> reporting-year u1900)  ERR-INVALID-PARAMS)
    (map-set emission-reports
      { report-id: new-id }
      {
        member-id:       mid,
        reporting-year:  reporting-year,
        actual-kt-co2e:  actual-kt-co2e,
        methodology:     methodology,
        submitted-block: stacks-block-height,
        is-verified:     false,
        verified-by:     none
      })
    (var-set emission-report-count new-id)
    (ok new-id)
  )
)

;; Verify an emission report (a different active member)
(define-public (verify-emission-report (report-id uint))
  (let
    (
      (mid-opt (caller-member-id))
      (mid     (unwrap! mid-opt ERR-NOT-MEMBER))
      (rpt     (unwrap! (map-get? emission-reports { report-id: report-id })
                        ERR-NOT-MEMBER))
    )
    (asserts! (is-active-member tx-sender) ERR-NOT-MEMBER)
    (asserts! (not (is-eq mid (get member-id rpt))) ERR-NOT-AUTHORIZED)
    (asserts! (not (get is-verified rpt)) ERR-ALREADY-RATIFIED)
    (map-set emission-reports
      { report-id: report-id }
      (merge rpt { is-verified: true, verified-by: (some mid) }))
    (ok true)
  )
)

;; ---------------------------------------------------------------------------
;; Read-Only Queries
;; ---------------------------------------------------------------------------

(define-read-only (get-member (member-id uint))
  (map-get? members { member-id: member-id })
)

(define-read-only (get-member-by-principal (addr principal))
  (match (map-get? principal-to-member { address: addr })
    entry (map-get? members { member-id: (get member-id entry) })
    none)
)

(define-read-only (get-policy (policy-id uint))
  (map-get? policies { policy-id: policy-id })
)

(define-read-only (get-policy-vote (policy-id uint) (member-id uint))
  (map-get? policy-votes { policy-id: policy-id, member-id: member-id })
)

(define-read-only (get-emission-target (target-id uint))
  (map-get? emission-targets { target-id: target-id })
)

(define-read-only (get-roadmap (roadmap-id uint))
  (map-get? roadmaps { roadmap-id: roadmap-id })
)

(define-read-only (get-milestone (milestone-id uint))
  (map-get? milestones { milestone-id: milestone-id })
)

(define-read-only (get-emission-report (report-id uint))
  (map-get? emission-reports { report-id: report-id })
)

(define-read-only (get-total-members)
  (var-get member-count)
)

(define-read-only (get-total-policies)
  (var-get policy-count)
)

(define-read-only (get-total-targets)
  (var-get target-count)
)

(define-read-only (get-total-roadmaps)
  (var-get roadmap-count)
)

(define-read-only (get-total-milestones)
  (var-get milestone-count)
)

(define-read-only (get-total-emission-reports)
  (var-get emission-report-count)
)

(define-read-only (get-roadmap-milestone-count (roadmap-id uint))
  (default-to { count: u0 }
    (map-get? roadmap-milestone-count { roadmap-id: roadmap-id }))
)

(define-read-only (get-member-target-count (member-id uint))
  (default-to { count: u0 }
    (map-get? member-target-count { member-id: member-id }))
)

(define-read-only (get-member-roadmap-count (member-id uint))
  (default-to { count: u0 }
    (map-get? member-roadmap-count { member-id: member-id }))
)

;; Check whether a given policy has reached quorum
(define-read-only (policy-has-quorum (policy-id uint))
  (match (map-get? policies { policy-id: policy-id })
    pol (check-quorum
          (+ (+ (get yes-votes pol) (get no-votes pol))
             (get abstain-votes pol))
          (var-get member-count))
    false)
)

;; Check whether a given policy vote would pass the approval threshold
(define-read-only (policy-would-pass (policy-id uint))
  (match (map-get? policies { policy-id: policy-id })
    pol (check-approval (get yes-votes pol) (get total-rep-voted pol))
    false)
)

;; Compute remaining kilotonnes to be cut under a target given current emissions
(define-read-only (compute-remaining-reduction
    (target-id  uint)
    (current-kt uint))
  (match (map-get? emission-targets { target-id: target-id })
    tgt (let ((goal (get target-kt-co2e tgt)))
          (if (>= current-kt goal)
            (ok (- current-kt goal))
            (ok u0)))
    ERR-TARGET-NOT-FOUND)
)

;; Return the contract owner principal
(define-read-only (get-contract-owner)
  CONTRACT-OWNER
)
