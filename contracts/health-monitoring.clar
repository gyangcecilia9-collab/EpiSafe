;; health-monitoring.clar
;; EpiSafe Smart Epidemic Alert Contracts - Health Data Monitoring System
;; Handles health case reports, threshold management, and automated triggers

;; ======================================================
;; CONSTANTS AND ERROR CODES
;; ======================================================

(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u200))
(define-constant err-not-found (err u201))
(define-constant err-already-exists (err u202))
(define-constant err-unauthorized (err u203))
(define-constant err-invalid-input (err u204))
(define-constant err-invalid-case-count (err u205))
(define-constant err-reporter-not-verified (err u206))
(define-constant err-invalid-region (err u207))
(define-constant err-threshold-exceeded (err u208))
(define-constant err-insufficient-permissions (err u209))
(define-constant err-invalid-disease-code (err u210))
(define-constant err-report-already-verified (err u211))
(define-constant err-invalid-threshold-level (err u212))

;; Reporter permission levels
(define-constant permission-observer u1)      ;; Can view data only
(define-constant permission-reporter u2)      ;; Can submit case reports
(define-constant permission-verifier u3)      ;; Can verify reports
(define-constant permission-analyst u4)       ;; Can set thresholds
(define-constant permission-admin u5)         ;; Full access

;; Report verification status
(define-constant verification-pending u0)
(define-constant verification-approved u1)
(define-constant verification-rejected u2)
(define-constant verification-flagged u3)

;; Alert threshold levels
(define-constant threshold-yellow u1)    ;; Watch level
(define-constant threshold-orange u2)    ;; Warning level
(define-constant threshold-red u3)       ;; Emergency level

;; System constants
(define-constant max-case-count u1000000)    ;; Maximum cases per report
(define-constant max-region-length u50)
(define-constant max-disease-code-length u20)
(define-constant max-report-notes-length u300)
(define-constant blocks-per-day u144)         ;; Approximate blocks per day
(define-constant blocks-per-week u1008)       ;; Approximate blocks per week

;; ======================================================
;; DATA VARIABLES
;; ======================================================

(define-data-var reporter-id-nonce uint u0)
(define-data-var report-id-nonce uint u0)
(define-data-var threshold-id-nonce uint u0)
(define-data-var total-reporters uint u0)
(define-data-var total-reports uint u0)
(define-data-var system-active bool true)
(define-data-var auto-alert-enabled bool true)

;; ======================================================
;; DATA MAPS
;; ======================================================

;; Health data reporters (hospitals, clinics, health workers)
(define-map health-reporters
    { reporter-id: uint }
    {
        principal: principal,
        organization-name: (string-ascii 100),
        region: (string-ascii 50),
        reporter-type: (string-ascii 50), ;; hospital, clinic, lab, health-dept
        permission-level: uint,
        verified: bool,
        registration-date: uint,
        total-reports: uint,
        verified-reports: uint,
        active: bool
    }
)

;; Principal to reporter ID mapping
(define-map reporter-principals
    { principal: principal }
    { reporter-id: uint }
)

;; Health case reports
(define-map case-reports
    { report-id: uint }
    {
        reporter-id: uint,
        region: (string-ascii 50),
        disease-code: (string-ascii 20),
        case-count: uint,
        report-date: uint,
        report-period-start: uint,
        report-period-end: uint,
        verification-status: uint,
        verified-by: (optional uint),
        verification-date: (optional uint),
        notes: (string-ascii 300),
        data-quality-score: uint
    }
)

;; Alert thresholds by region and disease
(define-map alert-thresholds
    { region: (string-ascii 50), disease-code: (string-ascii 20) }
    {
        threshold-id: uint,
        yellow-threshold: uint,
        orange-threshold: uint,
        red-threshold: uint,
        time-window-blocks: uint,
        population-base: uint,
        last-updated: uint,
        updated-by: uint
    }
)

;; Aggregated health data by region, disease, and time period
(define-map health-aggregates
    { region: (string-ascii 50), disease-code: (string-ascii 20), period-start: uint }
    {
        total-cases: uint,
        report-count: uint,
        verified-cases: uint,
        period-end: uint,
        max-daily-cases: uint,
        trend-direction: uint, ;; 0=stable, 1=increasing, 2=decreasing
        alert-triggered: bool
    }
)

;; Historical case data for trend analysis
(define-map historical-data
    { region: (string-ascii 50), disease-code: (string-ascii 20), week-start: uint }
    {
        weekly-cases: uint,
        weekly-reports: uint,
        growth-rate: uint,
        moving-average: uint,
        anomaly-detected: bool
    }
)

;; Automated alert triggers
(define-map alert-triggers
    { trigger-id: uint }
    {
        region: (string-ascii 50),
        disease-code: (string-ascii 20),
        trigger-type: (string-ascii 30), ;; threshold, trend, anomaly
        threshold-level: uint,
        case-count: uint,
        trigger-date: uint,
        alert-recommended: bool,
        processed: bool
    }
)

;; Data quality metrics
(define-map quality-metrics
    { reporter-id: uint }
    {
        total-submissions: uint,
        verified-submissions: uint,
        rejected-submissions: uint,
        average-quality-score: uint,
        reliability-score: uint,
        last-assessment: uint
    }
)

;; ======================================================
;; PRIVATE FUNCTIONS
;; ======================================================

;; Generate next reporter ID
(define-private (get-next-reporter-id)
    (let ((current-id (var-get reporter-id-nonce)))
        (var-set reporter-id-nonce (+ current-id u1))
        (+ current-id u1)
    )
)

;; Generate next report ID
(define-private (get-next-report-id)
    (let ((current-id (var-get report-id-nonce)))
        (var-set report-id-nonce (+ current-id u1))
        (+ current-id u1)
    )
)

;; Generate next threshold ID
(define-private (get-next-threshold-id)
    (let ((current-id (var-get threshold-id-nonce)))
        (var-set threshold-id-nonce (+ current-id u1))
        (+ current-id u1)
    )
)

;; Check if reporter exists and is verified
(define-private (reporter-verified (reporter-id uint))
    (match (map-get? health-reporters { reporter-id: reporter-id })
        reporter-data
            (and (get verified reporter-data) (get active reporter-data))
        false
    )
)

;; Check if reporter has sufficient permissions
(define-private (has-reporter-permission (reporter-id uint) (required-level uint))
    (match (map-get? health-reporters { reporter-id: reporter-id })
        reporter-data
            (>= (get permission-level reporter-data) required-level)
        false
    )
)

;; Calculate data quality score based on various factors
(define-private (calculate-quality-score (case-count uint) (reporter-reliability uint))
    (let (
        (base-score u80)
        (count-factor (if (> case-count u100) u10 u20)) ;; Higher penalty for very high counts
        (reliability-bonus (/ (* reporter-reliability u20) u100))
    )
        (+ (- base-score count-factor) reliability-bonus)
    )
)

;; Check if thresholds are exceeded
(define-private (check-threshold-exceeded 
    (region (string-ascii 50)) 
    (disease-code (string-ascii 20)) 
    (case-count uint)
)
    (match (map-get? alert-thresholds { region: region, disease-code: disease-code })
        threshold-data
            (if (>= case-count (get red-threshold threshold-data))
                threshold-red
                (if (>= case-count (get orange-threshold threshold-data))
                    threshold-orange
                    (if (>= case-count (get yellow-threshold threshold-data))
                        threshold-yellow
                        u0 ;; No threshold exceeded
                    )
                )
            )
        u0 ;; No thresholds set
    )
)

;; Update aggregated data
(define-private (update-health-aggregates 
    (region (string-ascii 50))
    (disease-code (string-ascii 20))
    (case-count uint)
    (period-start uint)
)
    (let (
        (current-aggregate (default-to
            { 
                total-cases: u0, 
                report-count: u0, 
                verified-cases: u0, 
                period-end: u0,
                max-daily-cases: u0,
                trend-direction: u0,
                alert-triggered: false
            }
            (map-get? health-aggregates { region: region, disease-code: disease-code, period-start: period-start })
        ))
    )
        (map-set health-aggregates
            { region: region, disease-code: disease-code, period-start: period-start }
            {
                total-cases: (+ (get total-cases current-aggregate) case-count),
                report-count: (+ (get report-count current-aggregate) u1),
                verified-cases: (get verified-cases current-aggregate), ;; Updated separately after verification
                period-end: stacks-block-height,
                max-daily-cases: (if (> case-count (get max-daily-cases current-aggregate))
                    case-count
                    (get max-daily-cases current-aggregate)
                ),
                trend-direction: (get trend-direction current-aggregate),
                alert-triggered: (get alert-triggered current-aggregate)
            }
        )
    )
)

;; ======================================================
;; PUBLIC FUNCTIONS - REPORTER MANAGEMENT
;; ======================================================

;; Register a new health data reporter
(define-public (register-health-reporter
    (organization-name (string-ascii 100))
    (region (string-ascii 50))
    (reporter-type (string-ascii 50))
    (permission-level uint)
)
    (let (
        (reporter-id (get-next-reporter-id))
        (caller tx-sender)
    )
        ;; Validate inputs
        (asserts! (> (len organization-name) u0) err-invalid-input)
        (asserts! (> (len region) u0) err-invalid-region)
        (asserts! (<= permission-level permission-admin) err-invalid-input)
        
        ;; Check if principal is already registered
        (asserts! (is-none (map-get? reporter-principals { principal: caller })) err-already-exists)
        
        ;; Register reporter (initially unverified)
        (map-set health-reporters
            { reporter-id: reporter-id }
            {
                principal: caller,
                organization-name: organization-name,
                region: region,
                reporter-type: reporter-type,
                permission-level: permission-level,
                verified: false, ;; Requires admin verification
                registration-date: stacks-block-height,
                total-reports: u0,
                verified-reports: u0,
                active: true
            }
        )
        
        ;; Map principal to reporter ID
        (map-set reporter-principals
            { principal: caller }
            { reporter-id: reporter-id }
        )
        
        ;; Initialize quality metrics
        (map-set quality-metrics
            { reporter-id: reporter-id }
            {
                total-submissions: u0,
                verified-submissions: u0,
                rejected-submissions: u0,
                average-quality-score: u80, ;; Start with neutral score
                reliability-score: u80,
                last-assessment: stacks-block-height
            }
        )
        
        ;; Update total reporters count
        (var-set total-reporters (+ (var-get total-reporters) u1))
        
        (ok reporter-id)
    )
)

;; Verify a health reporter (admin only)
(define-public (verify-reporter (reporter-id uint))
    (begin
        ;; Check admin privileges
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        
        ;; Update reporter verification status
        (match (map-get? health-reporters { reporter-id: reporter-id })
            reporter-data
                (begin
                    (map-set health-reporters
                        { reporter-id: reporter-id }
                        (merge reporter-data { verified: true })
                    )
                    (ok true)
                )
            err-not-found
        )
    )
)

;; ======================================================
;; PUBLIC FUNCTIONS - CASE REPORTING
;; ======================================================

;; Submit a health case report
(define-public (submit-case-report
    (region (string-ascii 50))
    (disease-code (string-ascii 20))
    (case-count uint)
    (report-period-days uint)
    (notes (string-ascii 300))
)
    (let (
        (report-id (get-next-report-id))
        (caller-reporter (get-reporter-id tx-sender))
        (period-start (- stacks-block-height (* report-period-days blocks-per-day)))
        (period-end stacks-block-height)
    )
        ;; Check if caller is registered reporter
        (asserts! (is-some caller-reporter) err-unauthorized)
        
        ;; Get reporter ID from option
        (match caller-reporter
            reporter-id-data
                (let ((reporter-id (get reporter-id reporter-id-data)))
                    ;; Check reporter is verified
                    (asserts! (reporter-verified reporter-id) err-reporter-not-verified)
                    
                    ;; Check reporter has permission to submit reports
                    (asserts! (has-reporter-permission reporter-id permission-reporter) err-insufficient-permissions)
                    
                    ;; Validate inputs
                    (asserts! (> (len region) u0) err-invalid-region)
                    (asserts! (> (len disease-code) u0) err-invalid-disease-code)
                    (asserts! (<= case-count max-case-count) err-invalid-case-count)
                    (asserts! (> report-period-days u0) err-invalid-input)
                    
                    ;; Get reporter quality metrics for scoring
                    (let (
                        (quality-data (default-to
                            { total-submissions: u0, verified-submissions: u0, rejected-submissions: u0, average-quality-score: u80, reliability-score: u80, last-assessment: u0 }
                            (map-get? quality-metrics { reporter-id: reporter-id })
                        ))
                        (quality-score (calculate-quality-score case-count (get reliability-score quality-data)))
                    )
                        ;; Create case report
                        (map-set case-reports
                            { report-id: report-id }
                            {
                                reporter-id: reporter-id,
                                region: region,
                                disease-code: disease-code,
                                case-count: case-count,
                                report-date: stacks-block-height,
                                report-period-start: period-start,
                                report-period-end: period-end,
                                verification-status: verification-pending,
                                verified-by: none,
                                verification-date: none,
                                notes: notes,
                                data-quality-score: quality-score
                            }
                        )
                        
                        ;; Update reporter statistics
                        (match (map-get? health-reporters { reporter-id: reporter-id })
                            reporter-data
                                (map-set health-reporters
                                    { reporter-id: reporter-id }
                                    (merge reporter-data { total-reports: (+ (get total-reports reporter-data) u1) })
                                )
                            false
                        )
                        
                        ;; Update quality metrics
                        (map-set quality-metrics
                            { reporter-id: reporter-id }
                            (merge quality-data { total-submissions: (+ (get total-submissions quality-data) u1) })
                        )
                        
                        ;; Update aggregated data
                        (update-health-aggregates region disease-code case-count period-start)
                        
                        ;; Check for threshold exceedance and auto-alerts
                        (if (var-get auto-alert-enabled)
                            (let (
                                (threshold-level (check-threshold-exceeded region disease-code case-count))
                            )
                                (if (> threshold-level u0)
                                    ;; Threshold exceeded - could trigger alert creation here
                                    ;; For now, just record the trigger
                                    (map-set alert-triggers
                                        { trigger-id: report-id } ;; Using report-id as trigger-id for simplicity
                                        {
                                            region: region,
                                            disease-code: disease-code,
                                            trigger-type: "threshold",
                                            threshold-level: threshold-level,
                                            case-count: case-count,
                                            trigger-date: stacks-block-height,
                                            alert-recommended: true,
                                            processed: false
                                        }
                                    )
                                    false
                                )
                            )
                            false
                        )
                        
                        ;; Update total reports count
                        (var-set total-reports (+ (var-get total-reports) u1))
                        
                        (ok report-id)
                    )
                )
            err-unauthorized
        )
    )
)

;; Verify a case report
(define-public (verify-case-report
    (report-id uint)
    (verification-status uint)
    (notes (string-ascii 300))
)
    (let (
        (caller-reporter (get-reporter-id tx-sender))
    )
        ;; Check if caller is registered reporter with verifier permissions
        (asserts! (is-some caller-reporter) err-unauthorized)
        
        ;; Get reporter ID and validate
        (match caller-reporter
            reporter-id-data
                (let ((verifier-id (get reporter-id reporter-id-data)))
                    ;; Check verifier is verified and has permission
                    (asserts! (reporter-verified verifier-id) err-reporter-not-verified)
                    (asserts! (has-reporter-permission verifier-id permission-verifier) err-insufficient-permissions)
                    
                    ;; Get report data
                    (match (map-get? case-reports { report-id: report-id })
                        report-data
                            (begin
                                ;; Check report is not already verified
                                (asserts! (is-eq (get verification-status report-data) verification-pending) err-report-already-verified)
                                
                                ;; Validate verification status
                                (asserts! (<= verification-status verification-flagged) err-invalid-input)
                                
                                ;; Update report verification
                                (map-set case-reports
                                    { report-id: report-id }
                                    (merge report-data 
                                        {
                                            verification-status: verification-status,
                                            verified-by: (some verifier-id),
                                            verification-date: (some stacks-block-height)
                                        }
                                    )
                                )
                                
                                ;; Update reporter statistics if approved
                                (if (is-eq verification-status verification-approved)
                                    (let (
                                        (reporter-id (get reporter-id report-data))
                                    )
                                        ;; Update reporter verified reports count
                                        (match (map-get? health-reporters { reporter-id: reporter-id })
                                            reporter-data
                                                (map-set health-reporters
                                                    { reporter-id: reporter-id }
                                                    (merge reporter-data { verified-reports: (+ (get verified-reports reporter-data) u1) })
                                                )
                                            false
                                        )
                                        
                                        ;; Update quality metrics
                                        (match (map-get? quality-metrics { reporter-id: reporter-id })
                                            quality-data
                                                (map-set quality-metrics
                                                    { reporter-id: reporter-id }
                                                    (merge quality-data { verified-submissions: (+ (get verified-submissions quality-data) u1) })
                                                )
                                            false
                                        )
                                    )
                                    false
                                )
                                
                                (ok true)
                            )
                        err-not-found
                    )
                )
            err-unauthorized
        )
    )
)

;; ======================================================
;; PUBLIC FUNCTIONS - THRESHOLD MANAGEMENT
;; ======================================================

;; Set alert thresholds for a region and disease
(define-public (set-alert-thresholds
    (region (string-ascii 50))
    (disease-code (string-ascii 20))
    (yellow-threshold uint)
    (orange-threshold uint)
    (red-threshold uint)
    (time-window-days uint)
    (population-base uint)
)
    (let (
        (threshold-id (get-next-threshold-id))
        (caller-reporter (get-reporter-id tx-sender))
        (time-window-blocks (* time-window-days blocks-per-day))
    )
        ;; Check if caller is registered reporter with analyst permissions
        (asserts! (is-some caller-reporter) err-unauthorized)
        
        ;; Get reporter ID and validate
        (match caller-reporter
            reporter-id-data
                (let ((analyst-id (get reporter-id reporter-id-data)))
                    ;; Check analyst is verified and has permission
                    (asserts! (reporter-verified analyst-id) err-reporter-not-verified)
                    (asserts! (has-reporter-permission analyst-id permission-analyst) err-insufficient-permissions)
                    
                    ;; Validate threshold logic (red > orange > yellow > 0)
                    (asserts! (and 
                        (> yellow-threshold u0)
                        (> orange-threshold yellow-threshold)
                        (> red-threshold orange-threshold)
                    ) err-invalid-threshold-level)
                    
                    ;; Validate other inputs
                    (asserts! (> (len region) u0) err-invalid-region)
                    (asserts! (> (len disease-code) u0) err-invalid-disease-code)
                    (asserts! (> time-window-days u0) err-invalid-input)
                    (asserts! (> population-base u0) err-invalid-input)
                    
                    ;; Set thresholds
                    (map-set alert-thresholds
                        { region: region, disease-code: disease-code }
                        {
                            threshold-id: threshold-id,
                            yellow-threshold: yellow-threshold,
                            orange-threshold: orange-threshold,
                            red-threshold: red-threshold,
                            time-window-blocks: time-window-blocks,
                            population-base: population-base,
                            last-updated: stacks-block-height,
                            updated-by: analyst-id
                        }
                    )
                    
                    (ok threshold-id)
                )
            err-unauthorized
        )
    )
)

;; ======================================================
;; READ-ONLY FUNCTIONS
;; ======================================================

;; Get health reporter information
(define-read-only (get-health-reporter (reporter-id uint))
    (map-get? health-reporters { reporter-id: reporter-id })
)

;; Get reporter ID by principal
(define-read-only (get-reporter-id (principal principal))
    (map-get? reporter-principals { principal: principal })
)

;; Get case report information
(define-read-only (get-case-report (report-id uint))
    (map-get? case-reports { report-id: report-id })
)

;; Get alert thresholds for region and disease
(define-read-only (get-alert-thresholds (region (string-ascii 50)) (disease-code (string-ascii 20)))
    (map-get? alert-thresholds { region: region, disease-code: disease-code })
)

;; Get aggregated health data
(define-read-only (get-health-aggregates (region (string-ascii 50)) (disease-code (string-ascii 20)) (period-start uint))
    (map-get? health-aggregates { region: region, disease-code: disease-code, period-start: period-start })
)

;; Get quality metrics for a reporter
(define-read-only (get-quality-metrics (reporter-id uint))
    (map-get? quality-metrics { reporter-id: reporter-id })
)

;; Get system statistics
(define-read-only (get-system-stats)
    {
        total-reporters: (var-get total-reporters),
        total-reports: (var-get total-reports),
        system-active: (var-get system-active),
        auto-alert-enabled: (var-get auto-alert-enabled),
        contract-owner: contract-owner,
        current-block: stacks-block-height
    }
)

;; ======================================================
;; ADMIN FUNCTIONS
;; ======================================================

;; Toggle auto-alert system (admin only)
(define-public (toggle-auto-alerts)
    (begin
        ;; Check admin privileges
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        
        ;; Toggle auto-alert status
        (var-set auto-alert-enabled (not (var-get auto-alert-enabled)))
        
        (ok (var-get auto-alert-enabled))
    )
)

;; Emergency system shutdown (admin only)
(define-public (toggle-system-active)
    (begin
        ;; Check admin privileges
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        
        ;; Toggle system status
        (var-set system-active (not (var-get system-active)))
        
        (ok (var-get system-active))
    )
)
