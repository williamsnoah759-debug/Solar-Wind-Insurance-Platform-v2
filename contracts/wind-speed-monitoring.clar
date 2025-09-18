;; title: wind-speed-monitoring
;; version: 1.0.0
;; summary: Wind speed and turbulence data for wind farm performance insurance
;; description: This contract manages wind speed measurements, turbulence data,
;;              and calculates performance metrics for wind farm insurance claims

;; constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-OWNER-ONLY (err u200))
(define-constant ERR-INVALID-DATA (err u201))
(define-constant ERR-MEASUREMENT-EXISTS (err u202))
(define-constant ERR-FARM-NOT-FOUND (err u203))
(define-constant ERR-THRESHOLD-EXCEEDED (err u204))
(define-constant ERR-INACTIVE-TURBINE (err u205))
(define-constant MINIMUM-OPERATIONAL-SPEED u3)
(define-constant MAXIMUM-OPERATIONAL-SPEED u25)
(define-constant CUT-IN-SPEED u4)
(define-constant CUT-OUT-SPEED u25)
(define-constant RATED-SPEED u12)
(define-constant CLAIM-THRESHOLD-PERCENTAGE u70)
(define-constant HIGH-TURBULENCE-THRESHOLD u15)

;; data vars
(define-data-var next-measurement-id uint u1)
(define-data-var next-farm-id uint u1)
(define-data-var next-turbine-id uint u1)
(define-data-var monitoring-enabled bool true)
(define-data-var emergency-stop bool false)

;; data maps
(define-map wind-farms
  { farm-id: uint }
  {
    owner: principal,
    location: (string-ascii 100),
    total-turbines: uint,
    total-capacity: uint,
    expected-daily-output: uint,
    optimal-wind-speed: uint,
    active: bool,
    registration-height: uint
  }
)

(define-map wind-turbines
  { turbine-id: uint }
  {
    farm-id: uint,
    turbine-name: (string-ascii 50),
    capacity: uint,
    hub-height: uint,
    rotor-diameter: uint,
    operational: bool,
    installation-date: uint
  }
)

(define-map wind-measurements
  { measurement-id: uint }
  {
    farm-id: uint,
    turbine-id: (optional uint),
    timestamp: uint,
    wind-speed: uint,
    wind-direction: uint,
    turbulence-intensity: uint,
    air-density: uint,
    data-source: (string-ascii 50),
    verified: bool,
    block-height: uint
  }
)

(define-map daily-wind-performance
  { farm-id: uint, date: uint }
  {
    avg-wind-speed: uint,
    max-wind-speed: uint,
    min-wind-speed: uint,
    avg-turbulence: uint,
    operational-hours: uint,
    expected-output: uint,
    performance-ratio: uint,
    measurements-count: uint,
    downtime-hours: uint,
    claim-triggered: bool
  }
)

(define-map turbine-performance
  { turbine-id: uint, date: uint }
  {
    avg-wind-speed: uint,
    energy-output: uint,
    operational-hours: uint,
    downtime-reason: (string-ascii 100),
    maintenance-required: bool
  }
)

(define-map authorized-monitors
  { monitor: principal }
  { active: bool, reliability-score: uint }
)

(define-map wind-farm-claims
  { farm-id: uint, claim-date: uint }
  {
    claim-amount: uint,
    performance-deficit: uint,
    wind-conditions: (string-ascii 200),
    processed: bool,
    payout-amount: uint,
    claim-type: (string-ascii 50)
  }
)

;; public functions

;; Register a new wind farm
(define-public (register-wind-farm (location (string-ascii 100))
                                  (total-turbines uint)
                                  (total-capacity uint)
                                  (expected-daily-output uint)
                                  (optimal-wind-speed uint))
  (let ((farm-id (var-get next-farm-id)))
    (asserts! (> total-turbines u0) ERR-INVALID-DATA)
    (asserts! (> total-capacity u0) ERR-INVALID-DATA)
    (asserts! (> expected-daily-output u0) ERR-INVALID-DATA)
    (asserts! (and (>= optimal-wind-speed CUT-IN-SPEED)
                   (<= optimal-wind-speed CUT-OUT-SPEED)) ERR-INVALID-DATA)
    (map-set wind-farms
      { farm-id: farm-id }
      {
        owner: tx-sender,
        location: location,
        total-turbines: total-turbines,
        total-capacity: total-capacity,
        expected-daily-output: expected-daily-output,
        optimal-wind-speed: optimal-wind-speed,
        active: true,
        registration-height: burn-block-height
      }
    )
    (var-set next-farm-id (+ farm-id u1))
    (ok farm-id)
  )
)

;; Register individual turbines within a farm
(define-public (register-turbine (farm-id uint)
                                (turbine-name (string-ascii 50))
                                (capacity uint)
                                (hub-height uint)
                                (rotor-diameter uint))
  (let ((turbine-id (var-get next-turbine-id))
        (farm-data (unwrap! (map-get? wind-farms { farm-id: farm-id }) ERR-FARM-NOT-FOUND)))
    (asserts! (is-eq tx-sender (get owner farm-data)) ERR-OWNER-ONLY)
    (asserts! (> capacity u0) ERR-INVALID-DATA)
    (asserts! (> hub-height u0) ERR-INVALID-DATA)
    (asserts! (> rotor-diameter u0) ERR-INVALID-DATA)
    (map-set wind-turbines
      { turbine-id: turbine-id }
      {
        farm-id: farm-id,
        turbine-name: turbine-name,
        capacity: capacity,
        hub-height: hub-height,
        rotor-diameter: rotor-diameter,
        operational: true,
        installation-date: (unwrap-panic (get-stacks-block-info? time burn-block-height))
      }
    )
    (var-set next-turbine-id (+ turbine-id u1))
    (ok turbine-id)
  )
)

;; Submit wind measurement data (authorized monitors only)
(define-public (submit-wind-data (farm-id uint)
                                (turbine-id (optional uint))
                                (wind-speed uint)
                                (wind-direction uint)
                                (turbulence-intensity uint)
                                (air-density uint)
                                (data-source (string-ascii 50)))
  (let ((measurement-id (var-get next-measurement-id))
        (farm-data (unwrap! (map-get? wind-farms { farm-id: farm-id }) ERR-FARM-NOT-FOUND)))
    (asserts! (var-get monitoring-enabled) ERR-OWNER-ONLY)
    (asserts! (not (var-get emergency-stop)) ERR-OWNER-ONLY)
    (asserts! (is-authorized-monitor tx-sender) ERR-OWNER-ONLY)
    (asserts! (get active farm-data) ERR-FARM-NOT-FOUND)
    (asserts! (and (>= wind-speed u0) (<= wind-speed u50)) ERR-INVALID-DATA)
    (asserts! (and (>= wind-direction u0) (<= wind-direction u360)) ERR-INVALID-DATA)
    (asserts! (and (>= turbulence-intensity u0) (<= turbulence-intensity u50)) ERR-INVALID-DATA)
    
    ;; Validate turbine if specified
    (match turbine-id
      turbine (let ((turbine-data (unwrap! (map-get? wind-turbines { turbine-id: turbine }) ERR-INACTIVE-TURBINE)))
        (asserts! (is-eq (get farm-id turbine-data) farm-id) ERR-INVALID-DATA)
        (asserts! (get operational turbine-data) ERR-INACTIVE-TURBINE)
        true)
      true
    )
    
    (map-set wind-measurements
      { measurement-id: measurement-id }
      {
        farm-id: farm-id,
        turbine-id: turbine-id,
        timestamp: (unwrap-panic (get-stacks-block-info? time burn-block-height)),
        wind-speed: wind-speed,
        wind-direction: wind-direction,
        turbulence-intensity: turbulence-intensity,
        air-density: air-density,
        data-source: data-source,
        verified: false,
        block-height: burn-block-height
      }
    )
    (var-set next-measurement-id (+ measurement-id u1))
    (unwrap-panic (update-wind-performance farm-id wind-speed turbulence-intensity))
    (ok measurement-id)
  )
)

;; Process wind farm insurance claim
(define-public (process-wind-claim (farm-id uint) (claim-date uint) (claim-type (string-ascii 50)))
  (let ((farm-data (unwrap! (map-get? wind-farms { farm-id: farm-id }) ERR-FARM-NOT-FOUND))
        (performance-data (unwrap! (map-get? daily-wind-performance { farm-id: farm-id, date: claim-date }) ERR-INVALID-DATA)))
    (asserts! (is-eq tx-sender (get owner farm-data)) ERR-OWNER-ONLY)
    (asserts! (not (get claim-triggered performance-data)) ERR-INVALID-DATA)
    (asserts! (< (get performance-ratio performance-data) CLAIM-THRESHOLD-PERCENTAGE) ERR-THRESHOLD-EXCEEDED)
    
    (let ((deficit (- u100 (get performance-ratio performance-data)))
          (base-payout (* (get expected-output performance-data) deficit))
          (claim-amount (/ base-payout u100))
          (wind-conditions (generate-wind-conditions-report performance-data)))
      (map-set wind-farm-claims
        { farm-id: farm-id, claim-date: claim-date }
        {
          claim-amount: claim-amount,
          performance-deficit: deficit,
          wind-conditions: wind-conditions,
          processed: false,
          payout-amount: u0,
          claim-type: claim-type
        }
      )
      (map-set daily-wind-performance
        { farm-id: farm-id, date: claim-date }
        (merge performance-data { claim-triggered: true })
      )
      (ok claim-amount)
    )
  )
)

;; Toggle turbine operational status
(define-public (toggle-turbine-status (turbine-id uint) (reason (string-ascii 100)))
  (let ((turbine-data (unwrap! (map-get? wind-turbines { turbine-id: turbine-id }) ERR-INACTIVE-TURBINE))
        (farm-data (unwrap! (map-get? wind-farms { farm-id: (get farm-id turbine-data) }) ERR-FARM-NOT-FOUND)))
    (asserts! (is-eq tx-sender (get owner farm-data)) ERR-OWNER-ONLY)
    (map-set wind-turbines
      { turbine-id: turbine-id }
      (merge turbine-data { operational: (not (get operational turbine-data)) })
    )
    ;; Update turbine performance record
    (let ((today (/ (unwrap-panic (get-stacks-block-info? time burn-block-height)) u86400)))
      (map-set turbine-performance
        { turbine-id: turbine-id, date: today }
        {
          avg-wind-speed: u0,
          energy-output: u0,
          operational-hours: u0,
          downtime-reason: reason,
          maintenance-required: (not (get operational turbine-data))
        }
      )
    )
    (ok true)
  )
)

;; Administrative functions
(define-public (add-authorized-monitor (monitor principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    (map-set authorized-monitors
      { monitor: monitor }
      { active: true, reliability-score: u100 }
    )
    (ok true)
  )
)

(define-public (verify-wind-measurement (measurement-id uint))
  (let ((measurement (unwrap! (map-get? wind-measurements { measurement-id: measurement-id }) ERR-INVALID-DATA)))
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    (map-set wind-measurements
      { measurement-id: measurement-id }
      (merge measurement { verified: true })
    )
    (ok true)
  )
)

(define-public (emergency-stop-monitoring)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-OWNER-ONLY)
    (var-set emergency-stop true)
    (var-set monitoring-enabled false)
    (ok true)
  )
)

;; read only functions
(define-read-only (get-wind-farm-info (farm-id uint))
  (map-get? wind-farms { farm-id: farm-id })
)

(define-read-only (get-turbine-info (turbine-id uint))
  (map-get? wind-turbines { turbine-id: turbine-id })
)

(define-read-only (get-wind-measurement (measurement-id uint))
  (map-get? wind-measurements { measurement-id: measurement-id })
)

(define-read-only (get-daily-wind-performance (farm-id uint) (date uint))
  (map-get? daily-wind-performance { farm-id: farm-id, date: date })
)

(define-read-only (get-turbine-performance (turbine-id uint) (date uint))
  (map-get? turbine-performance { turbine-id: turbine-id, date: date })
)

(define-read-only (get-wind-claim-info (farm-id uint) (claim-date uint))
  (map-get? wind-farm-claims { farm-id: farm-id, claim-date: claim-date })
)

(define-read-only (is-authorized-monitor (monitor principal))
  (default-to false (get active (map-get? authorized-monitors { monitor: monitor })))
)

(define-read-only (get-wind-contract-stats)
  {
    total-farms: (- (var-get next-farm-id) u1),
    total-turbines: (- (var-get next-turbine-id) u1),
    total-measurements: (- (var-get next-measurement-id) u1),
    monitoring-enabled: (var-get monitoring-enabled),
    emergency-stop: (var-get emergency-stop)
  }
)

;; private functions
(define-private (update-wind-performance (farm-id uint) (wind-speed uint) (turbulence uint))
  (let ((today (/ (unwrap-panic (get-stacks-block-info? time burn-block-height)) u86400))
        (current-data (default-to
          {
            avg-wind-speed: u0,
            max-wind-speed: u0,
            min-wind-speed: u999,
            avg-turbulence: u0,
            operational-hours: u0,
            expected-output: u0,
            performance-ratio: u0,
            measurements-count: u0,
            downtime-hours: u0,
            claim-triggered: false
          }
          (map-get? daily-wind-performance { farm-id: farm-id, date: today })))
        (farm-data (unwrap-panic (map-get? wind-farms { farm-id: farm-id }))))
    (let ((new-count (+ (get measurements-count current-data) u1))
          (new-avg-speed (/ (+ (* (get avg-wind-speed current-data) (get measurements-count current-data)) wind-speed) new-count))
          (new-max-speed (if (> wind-speed (get max-wind-speed current-data)) wind-speed (get max-wind-speed current-data)))
          (new-min-speed (if (< wind-speed (get min-wind-speed current-data)) wind-speed (get min-wind-speed current-data)))
          (new-avg-turbulence (/ (+ (* (get avg-turbulence current-data) (get measurements-count current-data)) turbulence) new-count))
          (performance-ratio (calculate-wind-performance-ratio new-avg-speed (get optimal-wind-speed farm-data))))
      (map-set daily-wind-performance
        { farm-id: farm-id, date: today }
        {
          avg-wind-speed: new-avg-speed,
          max-wind-speed: new-max-speed,
          min-wind-speed: new-min-speed,
          avg-turbulence: new-avg-turbulence,
          operational-hours: (get operational-hours current-data),
          expected-output: (get expected-daily-output farm-data),
          performance-ratio: performance-ratio,
          measurements-count: new-count,
          downtime-hours: (get downtime-hours current-data),
          claim-triggered: (get claim-triggered current-data)
        }
      )
      (ok true)
    )
  )
)

(define-private (calculate-wind-performance-ratio (avg-speed uint) (optimal-speed uint))
  (if (< avg-speed CUT-IN-SPEED)
    u0
    (if (> avg-speed CUT-OUT-SPEED)
      u0
      (if (<= avg-speed RATED-SPEED)
        (/ (* avg-speed u100) optimal-speed)
        u100
      )
    )
  )
)

(define-private (generate-wind-conditions-report (performance-data (tuple (avg-wind-speed uint) (max-wind-speed uint) (min-wind-speed uint) (avg-turbulence uint) (operational-hours uint) (expected-output uint) (performance-ratio uint) (measurements-count uint) (downtime-hours uint) (claim-triggered bool))))
  (if (< (get avg-wind-speed performance-data) CUT-IN-SPEED)
    "Low wind conditions - below cut-in speed"
    (if (> (get max-wind-speed performance-data) CUT-OUT-SPEED)
      "High wind conditions - exceeded cut-out speed"
      (if (> (get avg-turbulence performance-data) HIGH-TURBULENCE-THRESHOLD)
        "High turbulence conditions affecting performance"
        "Suboptimal wind conditions for energy generation"
      )
    )
  )
)

;; Initialize contract
(map-set authorized-monitors
  { monitor: CONTRACT-OWNER }
  { active: true, reliability-score: u100 }
)
