;; AccredDAO - Blockchain Accreditation Council
;; A decentralized system for certifying educational institutions

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-ALREADY-REGISTERED (err u101))
(define-constant ERR-NOT-FOUND (err u102))
(define-constant ERR-INVALID-STATUS (err u103))
(define-constant ERR-ALREADY-VOTED (err u104))
(define-constant ERR-NOT-COUNCIL-MEMBER (err u105))
(define-constant ERR-INVALID-APPLICATION (err u106))
(define-constant ERR-ACCREDITATION-EXISTS (err u107))
(define-constant ERR-EXPIRED (err u108))
(define-constant ERR-INSUFFICIENT-VOTES (err u109))

;; Accreditation validity period (in blocks, ~1 year)
(define-constant ACCREDITATION-PERIOD u52560)

;; Minimum votes required for approval
(define-constant MIN-APPROVAL-VOTES u3)

;; Data Variables
(define-data-var application-nonce uint u0)
(define-data-var council-member-count uint u0)

;; Data Maps

;; Council members mapping
(define-map council-members principal bool)

;; Institutions registry
(define-map institutions
  principal
  {
    name: (string-ascii 100),
    institution-type: (string-ascii 50),
    location: (string-ascii 100),
    registration-date: uint,
    status: (string-ascii 20)
  }
)

;; Accreditation records
(define-map accreditations
  principal
  {
    level: (string-ascii 50),
    issue-date: uint,
    expiry-date: uint,
    status: (string-ascii 20),
    issued-by: principal,
    certificate-id: uint
  }
)

;; Applications for accreditation
(define-map applications
  uint
  {
    institution: principal,
    application-date: uint,
    requested-level: (string-ascii 50),
    documentation-hash: (string-ascii 64),
    status: (string-ascii 20),
    votes-for: uint,
    votes-against: uint
  }
)

;; Track votes per application per council member
(define-map application-votes
  { application-id: uint, voter: principal }
  bool
)

;; Accreditation history for audit trail
(define-map accreditation-history
  { institution: principal, timestamp: uint }
  {
    action: (string-ascii 20),
    performed-by: principal,
    details: (string-ascii 100)
  }
)

;; Initialize contract - add deployer as first council member
(define-public (initialize)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)
    (map-set council-members CONTRACT-OWNER true)
    (var-set council-member-count u1)
    (ok true)
  )
)

;; Administrative Functions

;; Add a new council member
(define-public (add-council-member (member principal))
  (begin
    (asserts! (is-council-member tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (not (is-council-member member)) ERR-ALREADY-REGISTERED)
    (map-set council-members member true)
    (var-set council-member-count (+ (var-get council-member-count) u1))
    (ok true)
  )
)

;; Remove a council member
(define-public (remove-council-member (member principal))
  (begin
    (asserts! (is-council-member tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (not (is-eq member CONTRACT-OWNER)) ERR-NOT-AUTHORIZED)
    (asserts! (is-council-member member) ERR-NOT-FOUND)
    (map-set council-members member false)
    (var-set council-member-count (- (var-get council-member-count) u1))
    (ok true)
  )
)

;; Institution Functions

;; Register a new educational institution
(define-public (register-institution 
  (name (string-ascii 100))
  (institution-type (string-ascii 50))
  (location (string-ascii 100)))
  (let
    (
      (institution-id tx-sender)
    )
    (asserts! (is-none (map-get? institutions institution-id)) ERR-ALREADY-REGISTERED)
    (map-set institutions institution-id
      {
        name: name,
        institution-type: institution-type,
        location: location,
        registration-date: stacks-block-height,
        status: "active"
      }
    )
    (ok institution-id)
  )
)

;; Update institution details
(define-public (update-institution-details
  (name (string-ascii 100))
  (institution-type (string-ascii 50))
  (location (string-ascii 100)))
  (let
    (
      (institution-id tx-sender)
      (existing (unwrap! (map-get? institutions institution-id) ERR-NOT-FOUND))
    )
    (map-set institutions institution-id
      {
        name: name,
        institution-type: institution-type,
        location: location,
        registration-date: (get registration-date existing),
        status: (get status existing)
      }
    )
    (ok true)
  )
)

;; Apply for accreditation
(define-public (apply-for-accreditation
  (requested-level (string-ascii 50))
  (documentation-hash (string-ascii 64)))
  (let
    (
      (institution-id tx-sender)
      (application-id (+ (var-get application-nonce) u1))
    )
    (asserts! (is-some (map-get? institutions institution-id)) ERR-NOT-FOUND)
    (var-set application-nonce application-id)
    (map-set applications application-id
      {
        institution: institution-id,
        application-date: stacks-block-height,
        requested-level: requested-level,
        documentation-hash: documentation-hash,
        status: "pending",
        votes-for: u0,
        votes-against: u0
      }
    )
    (ok application-id)
  )
)

;; Council Functions

;; Vote on an application
(define-public (vote-on-application (application-id uint) (vote-for bool))
  (let
    (
      (application (unwrap! (map-get? applications application-id) ERR-INVALID-APPLICATION))
      (voter tx-sender)
      (vote-key { application-id: application-id, voter: voter })
    )
    (asserts! (is-council-member voter) ERR-NOT-COUNCIL-MEMBER)
    (asserts! (is-eq (get status application) "pending") ERR-INVALID-STATUS)
    (asserts! (is-none (map-get? application-votes vote-key)) ERR-ALREADY-VOTED)
    
    ;; Record vote
    (map-set application-votes vote-key true)
    
    ;; Update vote counts
    (if vote-for
      (map-set applications application-id
        (merge application { votes-for: (+ (get votes-for application) u1) })
      )
      (map-set applications application-id
        (merge application { votes-against: (+ (get votes-against application) u1) })
      )
    )
    (ok true)
  )
)

;; Issue accreditation after approval
(define-public (issue-accreditation (application-id uint))
  (let
    (
      (application (unwrap! (map-get? applications application-id) ERR-INVALID-APPLICATION))
      (institution-id (get institution application))
      (issuer tx-sender)
    )
    (asserts! (is-council-member issuer) ERR-NOT-COUNCIL-MEMBER)
    (asserts! (is-eq (get status application) "pending") ERR-INVALID-STATUS)
    (asserts! (>= (get votes-for application) MIN-APPROVAL-VOTES) ERR-INSUFFICIENT-VOTES)
    (asserts! (is-none (map-get? accreditations institution-id)) ERR-ACCREDITATION-EXISTS)
    
    ;; Update application status
    (map-set applications application-id
      (merge application { status: "approved" })
    )
    
    ;; Issue accreditation
    (map-set accreditations institution-id
      {
        level: (get requested-level application),
        issue-date: stacks-block-height,
        expiry-date: (+ stacks-block-height ACCREDITATION-PERIOD),
        status: "active",
        issued-by: issuer,
        certificate-id: application-id
      }
    )
    
    ;; Record in history
    (map-set accreditation-history
      { institution: institution-id, timestamp: stacks-block-height }
      {
        action: "issued",
        performed-by: issuer,
        details: "Accreditation granted"
      }
    )
    (ok true)
  )
)

;; Renew accreditation
(define-public (renew-accreditation (institution-id principal))
  (let
    (
      (accreditation (unwrap! (map-get? accreditations institution-id) ERR-NOT-FOUND))
      (renewer tx-sender)
    )
    (asserts! (is-council-member renewer) ERR-NOT-COUNCIL-MEMBER)
    (asserts! (is-eq (get status accreditation) "active") ERR-INVALID-STATUS)
    
    ;; Renew accreditation
    (map-set accreditations institution-id
      (merge accreditation
        {
          issue-date: stacks-block-height,
          expiry-date: (+ stacks-block-height ACCREDITATION-PERIOD),
          issued-by: renewer
        }
      )
    )
    
    ;; Record in history
    (map-set accreditation-history
      { institution: institution-id, timestamp: stacks-block-height }
      {
        action: "renewed",
        performed-by: renewer,
        details: "Accreditation renewed"
      }
    )
    (ok true)
  )
)

;; Suspend accreditation
(define-public (suspend-accreditation (institution-id principal) (reason (string-ascii 100)))
  (let
    (
      (accreditation (unwrap! (map-get? accreditations institution-id) ERR-NOT-FOUND))
      (suspender tx-sender)
    )
    (asserts! (is-council-member suspender) ERR-NOT-COUNCIL-MEMBER)
    (asserts! (is-eq (get status accreditation) "active") ERR-INVALID-STATUS)
    
    ;; Suspend accreditation
    (map-set accreditations institution-id
      (merge accreditation { status: "suspended" })
    )
    
    ;; Record in history
    (map-set accreditation-history
      { institution: institution-id, timestamp: stacks-block-height }
      {
        action: "suspended",
        performed-by: suspender,
        details: reason
      }
    )
    (ok true)
  )
)

;; Revoke accreditation
(define-public (revoke-accreditation (institution-id principal) (reason (string-ascii 100)))
  (let
    (
      (accreditation (unwrap! (map-get? accreditations institution-id) ERR-NOT-FOUND))
      (revoker tx-sender)
    )
    (asserts! (is-council-member revoker) ERR-NOT-COUNCIL-MEMBER)
    
    ;; Revoke accreditation
    (map-set accreditations institution-id
      (merge accreditation { status: "revoked" })
    )
    
    ;; Record in history
    (map-set accreditation-history
      { institution: institution-id, timestamp: stacks-block-height }
      {
        action: "revoked",
        performed-by: revoker,
        details: reason
      }
    )
    (ok true)
  )
)

;; Reactivate suspended accreditation
(define-public (reactivate-accreditation (institution-id principal))
  (let
    (
      (accreditation (unwrap! (map-get? accreditations institution-id) ERR-NOT-FOUND))
      (reactivator tx-sender)
    )
    (asserts! (is-council-member reactivator) ERR-NOT-COUNCIL-MEMBER)
    (asserts! (is-eq (get status accreditation) "suspended") ERR-INVALID-STATUS)
    
    ;; Reactivate accreditation
    (map-set accreditations institution-id
      (merge accreditation { status: "active" })
    )
    
    ;; Record in history
    (map-set accreditation-history
      { institution: institution-id, timestamp: stacks-block-height }
      {
        action: "reactivated",
        performed-by: reactivator,
        details: "Accreditation reactivated"
      }
    )
    (ok true)
  )
)

;; Read-only Functions

;; Check if an address is a council member
(define-read-only (is-council-member (member principal))
  (default-to false (map-get? council-members member))
)

;; Get institution details
(define-read-only (get-institution-details (institution-id principal))
  (ok (map-get? institutions institution-id))
)

;; Get accreditation status
(define-read-only (get-accreditation-status (institution-id principal))
  (ok (map-get? accreditations institution-id))
)

;; Get application details
(define-read-only (get-application-details (application-id uint))
  (ok (map-get? applications application-id))
)

;; Get application votes
(define-read-only (get-application-votes (application-id uint))
  (match (map-get? applications application-id)
    application (ok { votes-for: (get votes-for application), votes-against: (get votes-against application) })
    ERR-NOT-FOUND
  )
)

;; Check if a voter has voted on an application
(define-read-only (has-voted (application-id uint) (voter principal))
  (is-some (map-get? application-votes { application-id: application-id, voter: voter }))
)

;; Get accreditation history
(define-read-only (get-accreditation-history (institution-id principal) (timestamp uint))
  (ok (map-get? accreditation-history { institution: institution-id, timestamp: timestamp }))
)

;; Get total council members
(define-read-only (get-council-member-count)
  (ok (var-get council-member-count))
)

;; Get current application nonce
(define-read-only (get-application-nonce)
  (ok (var-get application-nonce))
)

;; Verify if accreditation is valid and not expired
(define-read-only (is-accreditation-valid (institution-id principal))
  (match (map-get? accreditations institution-id)
    accreditation
      (ok (and
        (is-eq (get status accreditation) "active")
        (> (get expiry-date accreditation) stacks-block-height)
      ))
    (ok false)
  )
)

;; title: accred-dao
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

