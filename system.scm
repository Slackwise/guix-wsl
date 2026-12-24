(use-modules (gnu)
             (gnu system images wsl2))

(operating-system
 (inherit wsl-os)
 (host-name "guix-wsl")
 (timezone "Etc/UTC")
 (locale "en_US.utf8")
 (users
  (cons (user-account
         (name "guix")
         (comment "Guix User")
         (group "users")
         (supplementary-groups '("wheel" "netdev")))
        %base-user-accounts)))
