(define-module (gnu bootloader guix-wsl)
  #:use-module (gnu bootloader)
  #:use-module (gnu system)
  #:use-module (gnu system images wsl2)
  #:use-module (guix gexp)
  #:export (guix-wsl-bootloader))

(define guix-wsl-bootloader
  (bootloader
    (inherit (bootloader-configuration-bootloader
              (operating-system-bootloader wsl-os)))
    (name 'guix-wsl)
    (configuration-file "/boot/guix-wsl/boot.cfg")
    (configuration-file-generator
     (lambda args
       (computed-file "guix-wsl-bootcfg"
                      #~(call-with-output-file #$output (lambda (port) #t)))))))
