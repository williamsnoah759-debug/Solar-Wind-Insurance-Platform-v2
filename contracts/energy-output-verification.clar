;; title: energy-output-verification
;; version: 1.0.0
;; summary: Smart meter integration for actual vs. expected energy production claims
;; description: This contract integrates with smart meters to verify actual energy production
;;              and automates claim validation and processing based on performance metrics

;; constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-OWNER-ONLY (err u300))
(define-constant ERR-INVALID-DATA (err u301))
(define-constant ERR-METER-NOT-FOUND (err u302))
(define-constant ERR-FACILITY-NOT-FOUND (err u303))
(define-constant ERR-CLAIM-ALREADY-PROCESSED (err u304))
(define-constant ERR-INSUFFICIENT-PERFORMANCE (err u305))
(define-constant ERR-UNAUTHORIZED-METER (err u306))
(define-constant MINIMUM-PERFORMANCE-THRESHOLD u60)
(define-constant MAXIMUM-DAILY-OUTPUT u1000000)
(define-constant CLAIM-PROCESSING-FEE u1000)
(define-constant VERIFICATION_PERIOD_HOURS u24)

;; data vars
(define-data-var next-facility-id uint u1)
(define-data-var next-meter-id uint u1)
(define-data-var next-reading-id uint u1)
(define-data-var system-enabled bool true)
(define-data-var total-verified-output uint u0)
(define-data-var total-claims-processed uint u0)

;; data maps
(define-map energy-facilities
  { facility-id: uint }
  {
    owner: principal,
    facility-name: (string-ascii 100),
    facility-type: (string-ascii 20),
    location: (string-ascii 100),
    installed-capacity: uint,
    expected-annual-output: uint,
    commissioning-date: uint,
    active: bool,
    insurance-policy-id: (string-ascii 50)
  }
)

(define-map smart-meters
  { meter-id: uint }
  {
    facility-id: uint,
    meter-serial: (string-ascii 50),
    manufacturer: (string-ascii 50),
    installation-date: uint,
    calibration-date: uint,
    accuracy-class: (string-ascii 10),
    communication-protocol: (string-ascii 30),
    active: bool,
    last-maintenance: uint
  }
)

(define-map energy-readings
  { reading-id: uint }
  {
    meter-id: uint,
    facility-id: uint,
    timestamp: uint,
    energy-produced: uint,
    power-output: uint,
    voltage: uint,
    current: uint,
    frequency: uint,
    data-quality: (string-ascii 20),
    verified: bool,
    block-recorded: uint
  }
)

(define-map daily-energy-summary
  { facility-id: uint, date: uint }
  {
    total-energy-produced: uint,
    expected-energy: uint,
    performance-ratio: uint,
    peak-power: uint,
    avg-power: uint,
    readings-count: uint,
    data-completeness: uint,
    anomalies-detected: uint,
    verified: bool
  }
)

(define-map performance-claims
  { facility-id: uint, claim-date: uint }
  {
    claim-id: (string-ascii 50),
    actual-output: uint,
    expected-output: uint,
    performance-deficit: uint,
    claim-amount: uint,
    verification-status: (string-ascii 20),
    processed: bool,
    payout-amount: uint,
    processing-date: uint
  }
)

(define-map authorized-data-providers
  { provider: principal }
  {
    active: bool,
    reputation-score: uint,
    total-readings-submitted: uint,
    accuracy-rating: uint
  }
)

(define-map meter-calibration-records
  { meter-id: uint, calibration-date: uint }
  {
    calibration-authority: (string-ascii 100),
    accuracy-verified: bool,
    drift-coefficient: uint,
    next-calibration-due: uint,
    calibration-certificate: (string-ascii 100)
  }
)

;; public functions

;; Register a new energy facility
(define-public (register-energy-facility (facility-name (string-ascii 100))
                                         (facility-type (string-ascii 20))
                                         (location (string-ascii 100))
                                         (installed-capacity uint)
                                         (expected-annual-output uint)
                                         (insurance-policy-id (string-ascii 50)))
  (let ((facility-id (var-get next-facility-id)))
    (asserts! (> installed-capacity u0) ERR-INVALID-DATA)
    (asserts! (> expected-annual-output u0) ERR-INVALID-DATA)
    (asserts! (< expected-annual-output (* MAXIMUM-DAILY-OUTPUT u365)) ERR-INVALID-DATA)
    (map-set energy-facilities
      { facility-id: facility-id }
      {
        owner: tx-sender,
        facility-name: facility-name,
        facility-type: facility-type,
        location: location,
        installed-capacity: installed-capacity,
        expected-annual-output: expected-annual-output,
        commissioning-date: (unwrap-panic (get-stacks-block-info? time burn-block-height)),
        active: true,
        insurance-policy-id: insurance-policy-id
      }
    )
    (var-set next-facility-id (+ facility-id u1))
    (ok facility-id)
  )
)

;; Register smart meter for a facility
(define-public (register-smart-meter (facility-id uint)
                                    (meter-serial (string-ascii 50))
                                    (manufacturer (string-ascii 50))
                                    (accuracy-class (string-ascii 10))
                                    (communication-protocol (string-ascii 30)))
  (let ((meter-id (var-get next-meter-id))
        (facility-data (unwrap! (map-get? energy-facilities { facility-id: facility-id }) ERR-FACILITY-NOT-FOUND)))
    (asserts! (is-eq tx-sender (get owner facility-data)) ERR-OWNER-ONLY)
    (asserts! (get active facility-data) ERR-FACILITY-NOT-FOUND)
    (map-set smart-meters
      { meter-id: meter-id }
      {
        facility-id: facility-id,
        meter-serial: meter-serial,
        manufacturer: manufacturer,
        installation-date: (unwrap-panic (get-stacks-block-info? time burn-block-height)),
        calibration-date: (unwrap-panic (get-stacks-block-info? time burn-block-height)),
        accuracy-class: accuracy-class,
        communication-protocol: communication-protocol,
        active: true,
        last-maintenance: (unwrap-panic (get-stacks-block-info? time burn-block-height))
      }
    )
    (var-set next-meter-id (+ meter-id u1))
    (ok meter-id)
  )
)

;; Submit energy reading from smart meter (authorized providers only)
(define-public (submit-energy-reading (meter-id uint)
                                     (energy-produced uint)
                                     (power-output uint)
                                     (voltage uint)
                                     (current uint)
                                     (frequency uint)
                                     (data-quality (string-ascii 20)))
  (let ((reading-id (var-get next-reading-id))
        (meter-data (unwrap! (map-get? smart-meters { meter-id: meter-id }) ERR-METER-NOT-FOUND))
        (facility-data (unwrap! (map-get? energy-facilities { facility-id: (get facility-id meter-data) }) ERR-FACILITY-NOT-FOUND)))
    (asserts! (var-get system-enabled) ERR-OWNER-ONLY)
    (asserts! (is-authorized-data-provider tx-sender) ERR-UNAUTHORIZED-METER)
    (asserts! (get active meter-data) ERR-METER-NOT-FOUND)
    (asserts! (get active facility-data) ERR-FACILITY-NOT-FOUND)
    (asserts! (> energy-produced u0) ERR-INVALID-DATA)
    (asserts! (<= energy-produced MAXIMUM-DAILY-OUTPUT) ERR-INVALID-DATA)
    (asserts! (> power-output u0) ERR-INVALID-DATA)
    (asserts! (and (>= voltage u200) (<= voltage u600)) ERR-INVALID-DATA)
    (asserts! (and (>= frequency u49) (<= frequency u51)) ERR-INVALID-DATA)
    
    (map-set energy-readings
      { reading-id: reading-id }
      {
        meter-id: meter-id,
        facility-id: (get facility-id meter-data),
        timestamp: (unwrap-panic (get-stacks-block-info? time burn-block-height)),
        energy-produced: energy-produced,
        power-output: power-output,
        voltage: voltage,
        current: current,
        frequency: frequency,
        data-quality: data-quality,
        verified: false,
        block-recorded: burn-block-height
      }
    )
    (var-set next-reading-id (+ reading-id u1))
    (unwrap-panic (update-daily-energy-summary (get facility-id meter-data) energy-produced power-output))
    (ok reading-id)
  )
)

;; Verify energy reading (contract owner or authorized verifier)
(define-public (verify-energy-reading (reading-id uint))
  (let ((reading-data (unwrap! (map-get? energy-readings { reading-id: reading-id }) ERR-INVALID-DATA)))
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER) (is-authorized-data-provider tx-sender)) ERR-OWNER-ONLY)
    (map-set energy-readings
      { reading-id: reading-id }
      (merge reading-data { verified: true })
    )
    (var-set total-verified-output (+ (var-get total-verified-output) (get energy-produced reading-data)))
    (ok true)
  )
)

;; Submit performance claim based on energy output data
(define-public (submit-performance-claim (facility-id uint)
                                        (claim-date uint)
                                        (claim-id (string-ascii 50)))
  (let ((facility-data (unwrap! (map-get? energy-facilities { facility-id: facility-id }) ERR-FACILITY-NOT-FOUND))
        (daily-summary (unwrap! (map-get? daily-energy-summary { facility-id: facility-id, date: claim-date }) ERR-INVALID-DATA)))
    (asserts! (is-eq tx-sender (get owner facility-data)) ERR-OWNER-ONLY)
    (asserts! (get verified daily-summary) ERR-INVALID-DATA)
    (asserts! (< (get performance-ratio daily-summary) MINIMUM-PERFORMANCE-THRESHOLD) ERR-INSUFFICIENT-PERFORMANCE)
    (asserts! (is-none (map-get? performance-claims { facility-id: facility-id, claim-date: claim-date })) ERR-CLAIM-ALREADY-PROCESSED)
    
    (let ((performance-deficit (- u100 (get performance-ratio daily-summary)))
          (expected-output (get expected-energy daily-summary))
          (actual-output (get total-energy-produced daily-summary))
          (base-claim-amount (* expected-output performance-deficit))
          (claim-amount (/ base-claim-amount u100)))
      (map-set performance-claims
        { facility-id: facility-id, claim-date: claim-date }
        {
          claim-id: claim-id,
          actual-output: actual-output,
          expected-output: expected-output,
          performance-deficit: performance-deficit,
          claim-amount: claim-amount,
          verification-status: "pending",
          processed: false,
          payout-amount: u0,
          processing-date: u0
        }
      )
      (ok claim-amount)
    )
  )
)

;; Process verified performance claim
(define-public (process-performance-claim (facility-id uint) (claim-date uint) (approved bool))
  (let ((claim-data (unwrap! (map-get? performance-claims { facility-id: facility-id, claim-date: claim-date }) ERR-INVALID-DATA))
        (facility-data (unwrap! (map-get? energy-facilities { facility-id: facility-id }) ERR-FACILITY-NOT-FOUND)))
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    (asserts! (not (get processed claim-data)) ERR-CLAIM-ALREADY-PROCESSED)
    
    (let ((payout-amount (if approved (get claim-amount claim-data) u0))
          (verification-status (if approved "approved" "rejected")))
      (map-set performance-claims
        { facility-id: facility-id, claim-date: claim-date }
        (merge claim-data {
          verification-status: verification-status,
          processed: true,
          payout-amount: payout-amount,
          processing-date: (unwrap-panic (get-stacks-block-info? time burn-block-height))
        })
      )
      (var-set total-claims-processed (+ (var-get total-claims-processed) u1))
      (ok payout-amount)
    )
  )
)

;; Record meter calibration
(define-public (record-meter-calibration (meter-id uint)
                                        (calibration-authority (string-ascii 100))
                                        (accuracy-verified bool)
                                        (drift-coefficient uint)
                                        (next-calibration-due uint)
                                        (calibration-certificate (string-ascii 100)))
  (let ((meter-data (unwrap! (map-get? smart-meters { meter-id: meter-id }) ERR-METER-NOT-FOUND))
        (facility-data (unwrap! (map-get? energy-facilities { facility-id: (get facility-id meter-data) }) ERR-FACILITY-NOT-FOUND))
        (calibration-date (unwrap-panic (get-stacks-block-info? time burn-block-height))))
    (asserts! (or (is-eq tx-sender (get owner facility-data)) (is-eq tx-sender CONTRACT-OWNER)) ERR-OWNER-ONLY)
    (map-set meter-calibration-records
      { meter-id: meter-id, calibration-date: calibration-date }
      {
        calibration-authority: calibration-authority,
        accuracy-verified: accuracy-verified,
        drift-coefficient: drift-coefficient,
        next-calibration-due: next-calibration-due,
        calibration-certificate: calibration-certificate
      }
    )
    ;; Update meter calibration date
    (map-set smart-meters
      { meter-id: meter-id }
      (merge meter-data { calibration-date: calibration-date })
    )
    (ok true)
  )
)

;; Administrative functions
(define-public (add-authorized-data-provider (provider principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    (map-set authorized-data-providers
      { provider: provider }
      {
        active: true,
        reputation-score: u100,
        total-readings-submitted: u0,
        accuracy-rating: u95
      }
    )
    (ok true)
  )
)

(define-public (toggle-facility-status (facility-id uint))
  (let ((facility-data (unwrap! (map-get? energy-facilities { facility-id: facility-id }) ERR-FACILITY-NOT-FOUND)))
    (asserts! (is-eq tx-sender (get owner facility-data)) ERR-OWNER-ONLY)
    (map-set energy-facilities
      { facility-id: facility-id }
      (merge facility-data { active: (not (get active facility-data)) })
    )
    (ok true)
  )
)

(define-public (emergency-system-shutdown)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    (var-set system-enabled false)
    (ok true)
  )
)

;; read only functions
(define-read-only (get-facility-info (facility-id uint))
  (map-get? energy-facilities { facility-id: facility-id })
)

(define-read-only (get-meter-info (meter-id uint))
  (map-get? smart-meters { meter-id: meter-id })
)

(define-read-only (get-energy-reading (reading-id uint))
  (map-get? energy-readings { reading-id: reading-id })
)

(define-read-only (get-daily-energy-summary (facility-id uint) (date uint))
  (map-get? daily-energy-summary { facility-id: facility-id, date: date })
)

(define-read-only (get-performance-claim (facility-id uint) (claim-date uint))
  (map-get? performance-claims { facility-id: facility-id, claim-date: claim-date })
)

(define-read-only (get-meter-calibration (meter-id uint) (calibration-date uint))
  (map-get? meter-calibration-records { meter-id: meter-id, calibration-date: calibration-date })
)

(define-read-only (is-authorized-data-provider (provider principal))
  (default-to false (get active (map-get? authorized-data-providers { provider: provider })))
)

(define-read-only (get-system-stats)
  {
    total-facilities: (- (var-get next-facility-id) u1),
    total-meters: (- (var-get next-meter-id) u1),
    total-readings: (- (var-get next-reading-id) u1),
    total-verified-output: (var-get total-verified-output),
    total-claims-processed: (var-get total-claims-processed),
    system-enabled: (var-get system-enabled)
  }
)

;; private functions
(define-private (update-daily-energy-summary (facility-id uint) (energy-produced uint) (power-output uint))
  (let ((today (/ (unwrap-panic (get-stacks-block-info? time burn-block-height)) u86400))
        (current-summary (default-to
          {
            total-energy-produced: u0,
            expected-energy: u0,
            performance-ratio: u0,
            peak-power: u0,
            avg-power: u0,
            readings-count: u0,
            data-completeness: u0,
            anomalies-detected: u0,
            verified: false
          }
          (map-get? daily-energy-summary { facility-id: facility-id, date: today })))
        (facility-data (unwrap-panic (map-get? energy-facilities { facility-id: facility-id }))))
    (let ((new-total-energy (+ (get total-energy-produced current-summary) energy-produced))
          (new-readings-count (+ (get readings-count current-summary) u1))
          (new-avg-power (/ (+ (* (get avg-power current-summary) (get readings-count current-summary)) power-output) new-readings-count))
          (new-peak-power (if (> power-output (get peak-power current-summary)) power-output (get peak-power current-summary)))
          (expected-daily-energy (/ (get expected-annual-output facility-data) u365))
          (performance-ratio (if (> expected-daily-energy u0) (/ (* new-total-energy u100) expected-daily-energy) u0)))
      (map-set daily-energy-summary
        { facility-id: facility-id, date: today }
        {
          total-energy-produced: new-total-energy,
          expected-energy: expected-daily-energy,
          performance-ratio: performance-ratio,
          peak-power: new-peak-power,
          avg-power: new-avg-power,
          readings-count: new-readings-count,
          data-completeness: (calculate-data-completeness new-readings-count),
          anomalies-detected: (get anomalies-detected current-summary),
          verified: false
        }
      )
      (ok true)
    )
  )
)

(define-private (calculate-data-completeness (readings-count uint))
  (let ((expected-readings-per-day u144)) ;; Every 10 minutes = 144 readings per day
    (if (>= readings-count expected-readings-per-day)
      u100
      (/ (* readings-count u100) expected-readings-per-day)
    )
  )
)

;; Initialize contract
(map-set authorized-data-providers
  { provider: CONTRACT-OWNER }
  {
    active: true,
    reputation-score: u100,
    total-readings-submitted: u0,
    accuracy-rating: u100
  }
)
