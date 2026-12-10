# Sourced by the local-only base-branch steps. Needs LAB, L (log) set.
unset NO_MISTAKES_GATE FM_GATE_REFUSE_BYPASS FM_ROOT_OVERRIDE FM_STATE_OVERRIDE FM_DATA_OVERRIDE FM_CONFIG_OVERRIDE FM_PROJECTS_OVERRIDE
export FM_HOME="$LAB"
run() {
  printf '$ %s\n' "$*" | sed "s|$LAB|\$LAB|g" >> "$L"
  local out rc
  out=$("$@" 2>&1); rc=$?
  printf '%s\n[rc=%s]\n' "$out" "$rc" | sed "s|$LAB|\$LAB|g" | tee -a "$L"
  return 0
}
note() { printf -- '--- %s\n' "$*" | tee -a "$L"; }
