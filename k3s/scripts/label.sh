# label.sh PATH...: gives files the SELinux type that the policy has for their path
check() { [ -z "$(restorecon -nvR "$@")" ]; }
apply() { restorecon -R "$@"; }
