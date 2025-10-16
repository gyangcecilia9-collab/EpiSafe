;; epidemic-alerts.clar
;; EpiSafe Smart Epidemic Alert Contracts - Alert Management System
;; Manages epidemic alerts, health authorities, and regional warnings

;; ======================================================
;; CONSTANTS AND ERROR CODES
;; ======================================================

(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-invalid-input (err u104))
(define-constant err-invalid-alert-level (err u105))
(define-constant err-authority-not-verified (err u106))
(define-constant err-invalid-region (err u107))
(define-constant err-alert-not-active (err u108))
(define-constant err-insufficient-permissions (err u109))
(define-constant err-invalid-disease-code (err u110))

;; Alert levels
(define-constant alert-level-green u0)    ;; Normal conditions
(define-constant alert-level-yellow u1)   ;; Increased surveillance
(define-constant alert-level-orange u2)   ;; Public health warning
(define-constant alert-level-red u3)      ;; Public health emergency

;; Authority permission levels
(define-constant permission-observer u1)    ;; Can view data only
(define-constant permission-reporter u2)    ;; Can report cases
(define-constant permission-local u3)       ;; Can issue local alerts
(define-constant permission-regional u4)    ;; Can issue regional alerts
(define-constant permission-national u5)    ;; Can issue national alerts

;; System constants
(define-constant max-region-length u50)
(define-constant max-disease-code-length u20)
(define-constant max-description-length u500)
(define-constant max-authority-name-length u100)

;; ======================================================
;; DATA VARIABLES
;; ======================================================

(define-data-var authority-id-nonce uint u0)
(define-data-var alert-id-nonce uint u0)
(define-data-var total-authorities uint u0)
(define-data-var total-alerts uint u0)
(define-data-var system-active bool true)

;; ======================================================
;; DATA MAPS
;; ======================================================

;; Health authority registration and profiles
(define-map health-authorities
    { authority-id: uint }
    {
        principal: principal,
        authority-name: (string-ascii 100),
        region-coverage: (string-ascii 50),
        permission-level: uint,
        verified: bool,
        registration-date: uint,
        contact-info: (string-ascii 200),
        active: bool
    }
)

;; Principal to authority ID mapping
(define-map authority-principals
    { principal: principal }
    { authority-id: uint }
)

;; Epidemic alerts
(define-map epidemic-alerts
    { alert-id: uint }
    {
        issuing-authority: uint,
        region: (string-ascii 50),
        disease-code: (string-ascii 20),
        alert-level: uint,
        issue-date: uint,
        expiry-date: uint,
        description: (string-ascii 500),
        active: bool,
        escalation-count: uint
    }
)

;; Current alert status by region and disease
(define-map current-alerts
    { region: (string-ascii 50), disease-code: (string-ascii 20) }
    {
        alert-id: uint,
        current-level: uint,
        last-updated: uint
    }
)

;; Alert history for tracking escalations and de-escalations
(define-map alert-history
    { history-id: uint }
    {
        alert-id: uint,
        previous-level: uint,
        new-level: uint,
        change-date: uint,
        reason: (string-ascii 200)
    }
)

;; Regional alert statistics
(define-map regional-stats
    { region: (string-ascii 50) }
    {
        total-alerts: uint,
        current-max-level: uint,
        last-alert-date: uint,
        active-alerts: uint
    }
)

;; Disease-specific information
(define-map disease-info
    { disease-code: (string-ascii 20) }
    {
        disease-name: (string-ascii 100),
        severity-multiplier: uint,
        default-duration: uint,
        requires-national-approval: bool
    }
)

;; ======================================================
;; PRIVATE FUNCTIONS
;; ======================================================

;; Generate next authority ID
(define-private (get-next-authority-id)
    (let ((current-id (var-get authority-id-nonce)))
        (var-set authority-id-nonce (+ current-id u1))
        (+ current-id u1)
    )
)

;; Generate next alert ID
(define-private (get-next-alert-id)
    (let ((current-id (var-get alert-id-nonce)))
        (var-set alert-id-nonce (+ current-id u1))
        (+ current-id u1)
    )
)

;; Check if authority exists and is verified
(define-private (authority-verified (authority-id uint))
    (match (map-get? health-authorities { authority-id: authority-id })
        authority-data
            (and (get verified authority-data) (get active authority-data))
        false
    )
)

;; Check if authority has sufficient permissions
(define-private (has-permission (authority-id uint) (required-level uint))
    (match (map-get? health-authorities { authority-id: authority-id })
        authority-data
            (>= (get permission-level authority-data) required-level)
        false
    )
)

;; Validate alert level
(define-private (valid-alert-level (level uint))
    (<= level alert-level-red)
)

;; Update regional statistics
(define-private (update-regional-stats (region (string-ascii 50)) (alert-level uint))
    (let (
        (current-stats (default-to 
            { total-alerts: u0, current-max-level: u0, last-alert-date: u0, active-alerts: u0 }
            (map-get? regional-stats { region: region })
        ))
    )
        (map-set regional-stats
            { region: region }
            {
                total-alerts: (+ (get total-alerts current-stats) u1),
                current-max-level: (if (> alert-level (get current-max-level current-stats))
                    alert-level
                    (get current-max-level current-stats)
                ),
                last-alert-date: stacks-block-height,
                active-alerts: (+ (get active-alerts current-stats) u1)
            }
        )
    )
)

;; ======================================================
;; PUBLIC FUNCTIONS - AUTHORITY MANAGEMENT
;; ======================================================

;; Register a new health authority
(define-public (register-health-authority 
    (authority-name (string-ascii 100))
    (region-coverage (string-ascii 50))
    (permission-level uint)
    (contact-info (string-ascii 200))
)
    (let (
        (authority-id (get-next-authority-id))
        (caller tx-sender)
    )
        ;; Validate inputs
        (asserts! (> (len authority-name) u0) err-invalid-input)
        (asserts! (> (len region-coverage) u0) err-invalid-input)
        (asserts! (<= permission-level permission-national) err-invalid-input)
        
        ;; Check if principal is already registered
        (asserts! (is-none (map-get? authority-principals { principal: caller })) err-already-exists)
        
        ;; Register authority (initially unverified)
        (map-set health-authorities
            { authority-id: authority-id }
            {
                principal: caller,
                authority-name: authority-name,
                region-coverage: region-coverage,
                permission-level: permission-level,
                verified: false, ;; Requires admin verification
                registration-date: stacks-block-height,
                contact-info: contact-info,
                active: true
            }
        )
        
        ;; Map principal to authority ID
        (map-set authority-principals
            { principal: caller }
            { authority-id: authority-id }
        )
        
        ;; Update total authorities count
        (var-set total-authorities (+ (var-get total-authorities) u1))
        
        (ok authority-id)
    )
)

;; Verify a health authority (admin only)
(define-public (verify-authority (authority-id uint))
    (begin
        ;; Check admin privileges
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        
        ;; Update authority verification status
        (match (map-get? health-authorities { authority-id: authority-id })
            authority-data
                (begin
                    (map-set health-authorities
                        { authority-id: authority-id }
                        (merge authority-data { verified: true })
                    )
                    (ok true)
                )
            err-not-found
        )
    )
)

;; ======================================================
;; PUBLIC FUNCTIONS - ALERT MANAGEMENT
;; ======================================================

;; Create a new epidemic alert
(define-public (create-epidemic-alert
    (region (string-ascii 50))
    (disease-code (string-ascii 20))
    (alert-level uint)
    (duration-days uint)
    (description (string-ascii 500))
)
    (let (
        (alert-id (get-next-alert-id))
        (caller-authority (get-authority-id tx-sender))
        (expiry-date (+ stacks-block-height (* duration-days u144))) ;; Approximate blocks per day
    )
        ;; Check if caller is registered authority
        (asserts! (is-some caller-authority) err-unauthorized)
        
        ;; Get authority ID from option
        (match caller-authority
            authority-id-data
                (let ((authority-id (get authority-id authority-id-data)))
                    ;; Check authority is verified
                    (asserts! (authority-verified authority-id) err-authority-not-verified)
                    
                    ;; Check permission level based on alert level
                    (asserts! (has-permission authority-id 
                        (if (<= alert-level alert-level-yellow)
                            permission-reporter
                            (if (<= alert-level alert-level-orange)
                                permission-local
                                permission-regional
                            )
                        )
                    ) err-insufficient-permissions)
                    
                    ;; Validate inputs
                    (asserts! (valid-alert-level alert-level) err-invalid-alert-level)
                    (asserts! (> (len region) u0) err-invalid-region)
                    (asserts! (> (len disease-code) u0) err-invalid-disease-code)
                    (asserts! (> duration-days u0) err-invalid-input)
                    
                    ;; Create alert
                    (map-set epidemic-alerts
                        { alert-id: alert-id }
                        {
                            issuing-authority: authority-id,
                            region: region,
                            disease-code: disease-code,
                            alert-level: alert-level,
                            issue-date: stacks-block-height,
                            expiry-date: expiry-date,
                            description: description,
                            active: true,
                            escalation-count: u0
                        }
                    )
                    
                    ;; Update current alerts for the region/disease combination
                    (map-set current-alerts
                        { region: region, disease-code: disease-code }
                        {
                            alert-id: alert-id,
                            current-level: alert-level,
                            last-updated: stacks-block-height
                        }
                    )
                    
                    ;; Update regional statistics
                    (update-regional-stats region alert-level)
                    
                    ;; Update total alerts count
                    (var-set total-alerts (+ (var-get total-alerts) u1))
                    
                    (ok alert-id)
                )
            err-unauthorized
        )
    )
)

;; Update alert level (escalate or de-escalate)
(define-public (update-alert-level
    (alert-id uint)
    (new-level uint)
    (reason (string-ascii 200))
)
    (let (
        (caller-authority (get-authority-id tx-sender))
    )
        ;; Check if caller is registered authority
        (asserts! (is-some caller-authority) err-unauthorized)
        
        ;; Get authority ID and validate
        (match caller-authority
            authority-id-data
                (let ((authority-id (get authority-id authority-id-data)))
                    ;; Check authority is verified
                    (asserts! (authority-verified authority-id) err-authority-not-verified)
                    
                    ;; Get alert data
                    (match (map-get? epidemic-alerts { alert-id: alert-id })
                        alert-data
                            (begin
                                ;; Check alert is active
                                (asserts! (get active alert-data) err-alert-not-active)
                                
                                ;; Check sufficient permissions for new level
                                (asserts! (has-permission authority-id
                                    (if (<= new-level alert-level-yellow)
                                        permission-reporter
                                        (if (<= new-level alert-level-orange)
                                            permission-local
                                            permission-regional
                                        )
                                    )
                                ) err-insufficient-permissions)
                                
                                ;; Validate new alert level
                                (asserts! (valid-alert-level new-level) err-invalid-alert-level)
                                
                                ;; Update alert
                                (map-set epidemic-alerts
                                    { alert-id: alert-id }
                                    (merge alert-data 
                                        {
                                            alert-level: new-level,
                                            escalation-count: (if (> new-level (get alert-level alert-data))
                                                (+ (get escalation-count alert-data) u1)
                                                (get escalation-count alert-data)
                                            )
                                        }
                                    )
                                )
                                
                                ;; Update current alerts
                                (map-set current-alerts
                                    { region: (get region alert-data), disease-code: (get disease-code alert-data) }
                                    {
                                        alert-id: alert-id,
                                        current-level: new-level,
                                        last-updated: stacks-block-height
                                    }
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

;; Deactivate an alert
(define-public (deactivate-alert (alert-id uint))
    (let (
        (caller-authority (get-authority-id tx-sender))
    )
        ;; Check if caller is registered authority
        (asserts! (is-some caller-authority) err-unauthorized)
        
        ;; Get authority ID and validate
        (match caller-authority
            authority-id-data
                (let ((authority-id (get authority-id authority-id-data)))
                    ;; Check authority is verified
                    (asserts! (authority-verified authority-id) err-authority-not-verified)
                    
                    ;; Get alert data and verify ownership or permissions
                    (match (map-get? epidemic-alerts { alert-id: alert-id })
                        alert-data
                            (begin
                                ;; Check if authority issued this alert or has sufficient permissions
                                (asserts! (or 
                                    (is-eq authority-id (get issuing-authority alert-data))
                                    (has-permission authority-id permission-regional)
                                ) err-insufficient-permissions)
                                
                                ;; Deactivate alert
                                (map-set epidemic-alerts
                                    { alert-id: alert-id }
                                    (merge alert-data { active: false })
                                )
                                
                                ;; Clear current alert if this was the active one
                                (match (map-get? current-alerts 
                                    { region: (get region alert-data), disease-code: (get disease-code alert-data) }
                                )
                                    current-alert
                                        (if (is-eq (get alert-id current-alert) alert-id)
                                            (map-delete current-alerts
                                                { region: (get region alert-data), disease-code: (get disease-code alert-data) }
                                            )
                                            true
                                        )
                                    true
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
;; READ-ONLY FUNCTIONS
;; ======================================================

;; Get health authority information
(define-read-only (get-health-authority (authority-id uint))
    (map-get? health-authorities { authority-id: authority-id })
)

;; Get authority ID by principal
(define-read-only (get-authority-id (principal principal))
    (map-get? authority-principals { principal: principal })
)

;; Get epidemic alert information
(define-read-only (get-epidemic-alert (alert-id uint))
    (map-get? epidemic-alerts { alert-id: alert-id })
)

;; Get current alert for region and disease
(define-read-only (get-current-alert (region (string-ascii 50)) (disease-code (string-ascii 20)))
    (map-get? current-alerts { region: region, disease-code: disease-code })
)

;; Get regional statistics
(define-read-only (get-regional-stats (region (string-ascii 50)))
    (map-get? regional-stats { region: region })
)

;; Get disease information
(define-read-only (get-disease-info (disease-code (string-ascii 20)))
    (map-get? disease-info { disease-code: disease-code })
)

;; Get system statistics
(define-read-only (get-system-stats)
    {
        total-authorities: (var-get total-authorities),
        total-alerts: (var-get total-alerts),
        system-active: (var-get system-active),
        contract-owner: contract-owner,
        current-block: stacks-block-height
    }
)

;; ======================================================
;; ADMIN FUNCTIONS
;; ======================================================

;; Add disease information (admin only)
(define-public (add-disease-info
    (disease-code (string-ascii 20))
    (disease-name (string-ascii 100))
    (severity-multiplier uint)
    (default-duration uint)
    (requires-national-approval bool)
)
    (begin
        ;; Check admin privileges
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        
        ;; Validate inputs
        (asserts! (> (len disease-code) u0) err-invalid-disease-code)
        (asserts! (> (len disease-name) u0) err-invalid-input)
        
        ;; Add disease info
        (map-set disease-info
            { disease-code: disease-code }
            {
                disease-name: disease-name,
                severity-multiplier: severity-multiplier,
                default-duration: default-duration,
                requires-national-approval: requires-national-approval
            }
        )
        
        (ok true)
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
