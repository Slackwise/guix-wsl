(use-modules (gnu)
             (gnu services)
             (gnu services base)
             (gnu packages package-management)
             (gnu system images wsl2))

(operating-system
  (inherit wsl-os)
  (services
   (modify-services (operating-system-user-services wsl-os)
     (guix-service-type config =>
       (guix-configuration
         (inherit config)
         (guix (current-guix)))))))
