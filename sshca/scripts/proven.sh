# proven.sh: PROBLEM is empty, or this fails with it. A simulation runs only the check,
# and says that something would come first: the host does not trust the authority yet.
check() { [ -z "$PROBLEM" ]; }
apply() { sr_fail "$PROBLEM" precondition; }
