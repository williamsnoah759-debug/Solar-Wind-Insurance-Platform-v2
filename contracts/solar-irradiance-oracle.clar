;; title: solar-irradiance-oracle
;; version: 1.0.0
;; summary: Solar irradiance and cloud cover data integration for solar farm protection
;; description: This contract manages solar irradiance measurements, cloud cover data,
;;              and calculates performance metrics for parametric insurance claims

;; constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-OWNER-ONLY (err u100))
(define-constant ERR-INVALID-DATA (err u101))
(define-constant ERR-MEASUREMENT-EXISTS (err u102))
(define-constant ERR-FARM-NOT-FOUND (err u103))
(define-constant ERR-THRESHOLD-EXCEEDED (err u104))
(define-constant MINIMUM-IRRADIANCE u200)
(define-constant MAXIMUM-IRRADIANCE u1200)
(define-constant CLAIM-THRESHOLD-PERCENTAGE u75)

;; data vars
(define-data-var next-measurement-id uint u1)
(define-data-var next-farm-id uint u1)
(define-data-var oracle-enabled bool true)
(define-data-var emergency-shutdown-status bool false)

;; data maps
(define-map solar-farms 
  { farm-id: uint }
  {
    owner: principal,
    location: (string-ascii 100),
    capacity: uint,
    expected-daily-output: uint,
    baseline-irradiance: uint,
    active: bool,
    registration-block: uint
  }
)

(define-map irradiance-measurements
  { measurement-id: uint }
  {
    farm-id: uint,
    timestamp: uint,
    irradiance-level: uint,
    cloud-cover-percentage: uint,
    temperature: uint,
    data-source: (string-ascii 50),
    verified: bool,
    block-height: uint
  }
)

(define-map daily-performance
  { farm-id: uint, date: uint }
  {
    avg-irradiance: uint,
    avg-cloud-cover: uint,
    expected-output: uint,
    performance-ratio: uint,
    measurements-count: uint,
    claim-triggered: bool
  }
)

(define-map authorized-oracles
  { oracle: principal }
  { active: bool, reputation: uint }
)

(define-map farm-claims
  { farm-id: uint, claim-date: uint }
  {
    claim-amount: uint,
    performance-deficit: uint,
    processed: bool,
    payout-amount: uint
  }
)

;; public functions

;; Register a new solar farm
(define-public (register-solar-farm (location (string-ascii 100)) 
                                   (capacity uint) 
                                   (expected-daily-output uint)
                                   (baseline-irradiance uint))
  (let ((farm-id (var-get next-farm-id)))
    (asserts! (> capacity u0) ERR-INVALID-DATA)
    (asserts! (> expected-daily-output u0) ERR-INVALID-DATA)
    (asserts! (and (>= baseline-irradiance MINIMUM-IRRADIANCE) 
                   (<= baseline-irradiance MAXIMUM-IRRADIANCE)) ERR-INVALID-DATA)
    (map-set solar-farms
      { farm-id: farm-id }
      {
        owner: tx-sender,
        location: location,
        capacity: capacity,
        expected-daily-output: expected-daily-output,
        baseline-irradiance: baseline-irradiance,
        active: true,
        registration-block: burn-block-height
      }
    )
    (var-set next-farm-id (+ farm-id u1))
    (ok farm-id)
  )
)

;; Submit irradiance measurement (authorized oracles only)
(define-public (submit-irradiance-data (farm-id uint)
                                      (irradiance-level uint)
                                      (cloud-cover-percentage uint)
                                      (temperature uint)
                                      (data-source (string-ascii 50)))
  (let ((measurement-id (var-get next-measurement-id))
        (farm-data (unwrap! (map-get? solar-farms { farm-id: farm-id }) ERR-FARM-NOT-FOUND)))
    (asserts! (var-get oracle-enabled) ERR-OWNER-ONLY)
    (asserts! (not (var-get emergency-shutdown-status)) ERR-OWNER-ONLY)
    (asserts! (is-authorized-oracle tx-sender) ERR-OWNER-ONLY)
    (asserts! (get active farm-data) ERR-FARM-NOT-FOUND)
    (asserts! (and (>= irradiance-level u0) (<= irradiance-level MAXIMUM-IRRADIANCE)) ERR-INVALID-DATA)
    (asserts! (and (>= cloud-cover-percentage u0) (<= cloud-cover-percentage u100)) ERR-INVALID-DATA)
    
    (map-set irradiance-measurements
      { measurement-id: measurement-id }
      {
        farm-id: farm-id,
        timestamp: (unwrap-panic (get-stacks-block-info? time burn-block-height)),
        irradiance-level: irradiance-level,
        cloud-cover-percentage: cloud-cover-percentage,
        temperature: temperature,
        data-source: data-source,
        verified: false,
        block-height: burn-block-height
      }
    )
    (var-set next-measurement-id (+ measurement-id u1))
    (unwrap-panic (update-daily-performance farm-id irradiance-level cloud-cover-percentage))
    (ok measurement-id)
  )
)

;; Verify measurement data (contract owner only)
(define-public (verify-measurement (measurement-id uint))
  (let ((measurement (unwrap! (map-get? irradiance-measurements { measurement-id: measurement-id }) ERR-INVALID-DATA)))
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    (map-set irradiance-measurements
      { measurement-id: measurement-id }
      (merge measurement { verified: true })
    )
    (ok true)
  )
)

;; Process insurance claim based on performance data
(define-public (process-claim (farm-id uint) (claim-date uint))
  (let ((farm-data (unwrap! (map-get? solar-farms { farm-id: farm-id }) ERR-FARM-NOT-FOUND))
        (performance-data (unwrap! (map-get? daily-performance { farm-id: farm-id, date: claim-date }) ERR-INVALID-DATA)))
    (asserts! (is-eq tx-sender (get owner farm-data)) ERR-OWNER-ONLY)
    (asserts! (not (get claim-triggered performance-data)) ERR-INVALID-DATA)
    (asserts! (< (get performance-ratio performance-data) CLAIM-THRESHOLD-PERCENTAGE) ERR-THRESHOLD-EXCEEDED)
    
    (let ((deficit (- u100 (get performance-ratio performance-data)))
          (base-payout (* (get expected-output performance-data) deficit))
          (claim-amount (/ base-payout u100)))
      (map-set farm-claims
        { farm-id: farm-id, claim-date: claim-date }
        {
          claim-amount: claim-amount,
          performance-deficit: deficit,
          processed: false,
          payout-amount: u0
        }
      )
      (map-set daily-performance
        { farm-id: farm-id, date: claim-date }
        (merge performance-data { claim-triggered: true })
      )
      (ok claim-amount)
    )
  )
)

;; Administrative functions
(define-public (add-authorized-oracle (oracle principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    (map-set authorized-oracles
      { oracle: oracle }
      { active: true, reputation: u100 }
    )
    (ok true)
  )
)

(define-public (toggle-farm-status (farm-id uint))
  (let ((farm-data (unwrap! (map-get? solar-farms { farm-id: farm-id }) ERR-FARM-NOT-FOUND)))
    (asserts! (is-eq tx-sender (get owner farm-data)) ERR-OWNER-ONLY)
    (map-set solar-farms
      { farm-id: farm-id }
      (merge farm-data { active: (not (get active farm-data)) })
    )
    (ok true)
  )
)

(define-public (emergency-shutdown)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    (var-set emergency-shutdown-status true)
    (var-set oracle-enabled false)
    (ok true)
  )
)

;; read only functions
(define-read-only (get-farm-info (farm-id uint))
  (map-get? solar-farms { farm-id: farm-id })
)

(define-read-only (get-measurement (measurement-id uint))
  (map-get? irradiance-measurements { measurement-id: measurement-id })
)

(define-read-only (get-daily-performance (farm-id uint) (date uint))
  (map-get? daily-performance { farm-id: farm-id, date: date })
)

(define-read-only (get-claim-info (farm-id uint) (claim-date uint))
  (map-get? farm-claims { farm-id: farm-id, claim-date: claim-date })
)

(define-read-only (is-authorized-oracle (oracle principal))
  (default-to false (get active (map-get? authorized-oracles { oracle: oracle })))
)

(define-read-only (get-contract-stats)
  {
    total-farms: (- (var-get next-farm-id) u1),
    total-measurements: (- (var-get next-measurement-id) u1),
    oracle-enabled: (var-get oracle-enabled),
    emergency-shutdown: (var-get emergency-shutdown-status)
  }
)

;; private functions
(define-private (update-daily-performance (farm-id uint) (irradiance uint) (cloud-cover uint))
  (let ((today (/ (unwrap-panic (get-stacks-block-info? time burn-block-height)) u86400))
        (current-data (default-to 
          {
            avg-irradiance: u0,
            avg-cloud-cover: u0,
            expected-output: u0,
            performance-ratio: u0,
            measurements-count: u0,
            claim-triggered: false
          }
          (map-get? daily-performance { farm-id: farm-id, date: today })))
        (farm-data (unwrap-panic (map-get? solar-farms { farm-id: farm-id }))))
    (let ((new-count (+ (get measurements-count current-data) u1))
          (new-avg-irradiance (/ (+ (* (get avg-irradiance current-data) (get measurements-count current-data)) irradiance) new-count))
          (new-avg-cloud-cover (/ (+ (* (get avg-cloud-cover current-data) (get measurements-count current-data)) cloud-cover) new-count))
          (performance-ratio (/ (* new-avg-irradiance u100) (get baseline-irradiance farm-data))))
      (map-set daily-performance
        { farm-id: farm-id, date: today }
        {
          avg-irradiance: new-avg-irradiance,
          avg-cloud-cover: new-avg-cloud-cover,
          expected-output: (get expected-daily-output farm-data),
          performance-ratio: performance-ratio,
          measurements-count: new-count,
          claim-triggered: (get claim-triggered current-data)
        }
      )
      (ok true)
    )
  )
)

;; Initialize contract
(map-set authorized-oracles
  { oracle: CONTRACT-OWNER }
  { active: true, reputation: u100 }
)
