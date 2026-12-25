(set! %load-path
      (append %load-path
              (list (string-append "/run/current-system/profile/share/guile/site/"
                                   (effective-version)))))

(use-modules (gnu)
             (gnu bootloader guix-wsl)
             (gnu packages admin)
             (gnu packages bash)
             (gnu packages compression)
             (gnu packages curl)
             (gnu packages dns)
             (gnu packages file)
             (gnu packages linux)
             (gnu packages lsof)
             (gnu services)
             (gnu services base)
             (gnu packages package-management)
             (gnu packages ssh)
             (gnu packages version-control)
             (gnu packages vim)
             (gnu packages web)
             (gnu system images wsl2)
             (guix build-system trivial)
             ((guix build syscalls) #:select (mounts mount-point mount-source))
             (guix gexp)
             ((guix licenses) #:prefix license:)
             (guix packages)
             ((srfi srfi-1) #:select (find remove)))

(define root-source
  (mount-source
   (or (find (lambda (entry) (string=? (mount-point entry) "/"))
             (mounts))
       (error "Could not determine the mounted root file system."))))

(define configuration-source
  (local-file (current-filename) "config.scm"))

(define (support-source name)
  (local-file
   (or (search-path %load-path (string-append "gnu/bootloader/" name))
       (error "Guix WSL support file not found" name))
   name))

(define bootloader-support
  (package
    (name "guix-wsl-bootloader")
    (version "1")
    (source #f)
    (build-system trivial-build-system)
    (arguments
     (list #:modules '((guix build utils))
           #:builder
           #~(begin
               (use-modules (guix build utils))
               (let* ((dir (string-append #$output "/share/guile/site/"
                                          (effective-version)
                                          "/gnu/bootloader"))
                      (bin (string-append #$output "/bin")))
                 (mkdir-p dir)
                 (mkdir-p bin)
                 (copy-file #$(support-source "guix-wsl.scm")
                            (string-append dir "/guix-wsl.scm"))
                 (copy-file #$(support-source "guix-wsl-system.sh")
                            (string-append dir "/guix-wsl-system.sh"))
                 (copy-file #$(support-source "guix-wsl-system.sh")
                            (string-append bin "/guix-wsl-system"))
                 (chmod (string-append bin "/guix-wsl-system") #o555)))))
    (home-page "https://github.com/Slackwise/guix-wsl")
    (synopsis "Guix System bootloader support for WSL")
    (description "Provide WSL bootloader and system generation support.")
    (license license:gpl3+)))

(define root-shell
  (let ((boot-root (wsl-boot-program "root"))
        (boot-guest (wsl-boot-program "guest")))
    (program-file
     "wsl-boot-shell"
     ;; Only the boot session starts Shepherd; logins use Guix's guest program.
     #~(let* ((args (cdr (command-line)))
              (boot-session?
               (or (equal? (getenv "GUIX_WSL_BOOT") "1")
                   (equal? args '("-c" "/bin/sh /etc/guix-wsl-boot"))
                   (equal? args '("-l" "-c" "/bin/sh /etc/guix-wsl-boot")))))
         (if boot-session?
             (if (file-exists? "/run/current-system")
                 (apply execl #$(file-append bash "/bin/bash") "bash" "-l" args)
                 (apply execl #$boot-root "wsl-boot-program" args))
             (let wait ((seconds 0))
               (cond
                ((and (file-exists? "/run/current-system")
                      (file-exists? "/var/run/shepherd/socket"))
                 (apply execl #$boot-guest "wsl-boot-program" args))
                ((>= seconds 120)
                 (error "Guix WSL startup did not complete; check /etc/wsl.conf."))
                (else (sleep 1) (wait (+ seconds 1))))))))))

(operating-system
  (inherit wsl-os)
  (bootloader
   (bootloader-configuration
     (inherit (operating-system-bootloader wsl-os))
     (bootloader guix-wsl-bootloader)))
  (file-systems
   (cons (file-system
           (mount-point "/")
           (device root-source)
           (type "ext4"))
         (operating-system-file-systems wsl-os)))
  (packages
   (append (list bootloader-support curl vim git jq net-tools (list isc-bind "utils")
                 openssh unzip zip file strace tcpdump htop lsof)
           (remove (lambda (package) (string=? (package-name package) "nvi"))
                   (operating-system-packages wsl-os))))
  (users
   (map (lambda (account)
          (if (string=? (user-account-name account) "root")
              (user-account (inherit account) (shell root-shell))
              account))
        (operating-system-users wsl-os)))
  (services
   (cons
    (simple-service 'wsl-default-configuration activation-service-type
      #~(let ((target "/etc/config.scm"))
          (unless (catch 'system-error
                    (lambda () (lstat target) #t)
                    (lambda args
                      (if (= ENOENT (system-error-errno args))
                          #f
                          (apply throw args))))
            (copy-file #$configuration-source target)
            (chmod target #o644))))
    (modify-services (operating-system-user-services wsl-os)
      (guix-service-type config =>
        (guix-configuration
          (inherit config)
          (guix (current-guix))))))))
