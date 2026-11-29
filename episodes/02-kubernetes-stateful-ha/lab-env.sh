# Source this file after confirming ctx and creating a fresh lab namespace.
# Keep Git Bash from rewriting container paths passed to native kubectl.exe.
if [ -n "${MSYSTEM:-}" ]; then export MSYS2_ARG_CONV_EXCL="*"; fi
k() { kubectl --context "${ctx:?set ctx first}" -n "${ns:?set ns first}" "$@"; }

# Deletes exactly one named lab Pod and checks that the replacement has a new UID.
replace_lab_pod() {
  local pod="${1:?pass a Pod name}" old_uid new_uid attempt
  case "$pod" in orders-0|rabbitmq-0|postgres-0) ;; *) return 2 ;; esac
  old_uid=$(k get pod "$pod" -o jsonpath='{.metadata.uid}') || return 1
  [ -n "$old_uid" ] || return 1
  k delete pod "$pod" --timeout=120s || return 1
  for ((attempt=0; attempt<60; attempt++)); do
    new_uid=$(k get pod "$pod" -o jsonpath='{.metadata.uid}' 2>/dev/null) || new_uid=''
    if [ -n "$new_uid" ] && [ "$new_uid" != "$old_uid" ]; then
      printf 'Original UID: %s\nReplacement UID: %s\n' "$old_uid" "$new_uid"
      k wait --for=condition=Ready "pod/$pod" --timeout=180s
      return $?
    fi
    sleep 2
  done
  printf 'No replacement confirmed for %s. Check Pod and PVC events.\n' "$pod" >&2
  return 1
}
