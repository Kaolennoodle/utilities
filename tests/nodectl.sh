#!/usr/bin/env bash
# Run from the repository root with Bash 5. No root, systemd or network needed.
# shellcheck disable=SC2034,SC2317,SC2329
set -u
[[ -f scripts/nodectl.sh ]] || exit 1
# Only load definitions, never execute the CLI or touch a host installation.
# shellcheck disable=SC1090
source <(sed '/^main() {/,$d' scripts/nodectl.sh)
root=$(mktemp -d) || exit 1
trap 'rm -rf "$root"' EXIT

test_setup() {
  local dir=$root/$1
  mkdir "$dir" && cd "$dir" || exit 1
  STATE_DIR=$dir/state STATE_FILE=$dir/state/state.env BACKUP_DIR=$dir/state/backup
  HY_DIR=$dir/hy HY_CONF=$dir/hy/config.yaml HY_BIN=$dir/hysteria
  HY_DATA=$dir/hy-data HY_ACME_DIR=$dir/hy-data/acme HY_SYSCTL_FILE=$dir/udp.conf
  SB_DIR=$dir/sb SB_CONF=$dir/sb/config.json SB_DATA=$dir/sb-data
  SB_DROPIN_DIR=$dir/dropin SB_DROPIN_FILE=$dir/dropin/nodectl.conf
  CDN_CERT=$dir/cdn/origin.pem CDN_KEY=$dir/cdn/origin.key
  CDN_DIR=$dir/cdn CDN_BIN=$dir/xray CDN_CONF=$dir/cdn/config.json CDN_UNIT=$dir/cdn.unit
  LEGACY_HY_STATE=$dir/legacy LEGACY_HY2_SHORTCUT=$dir/hy2 SHORTCUT=$dir/nodectl
  LEGACY_BBR_FILE=$dir/old-bbr LEGACY_BBR_MODLOAD=$dir/old-mod
  BBR_FILE=$dir/bbr BBR_MODLOAD=$dir/mod PROC_NET=$dir/proc
  mkdir -p "$HY_ACME_DIR" "$SB_DIR" "$HY_DIR" || exit 1
  printf '#!/bin/sh\nexit 0\n' >"$HY_BIN"
  cp "$HY_BIN" "$dir/sing-box"
  chmod +x "$HY_BIN" "$dir/sing-box"
  HY_ENABLED=yes HY_DOMAIN=example.org HY_PASSWORD='pass-word' HY_MASQ_URL=https://example.net
  HY_NAME='test node' IPS_DETECTED=1 PUB_IP4=192.0.2.1 PUB_IP6=2001:db8::1
  ASSUME_YES=1 UI_LANG=en
  trace=$dir/trace
  : >"$trace"
  mock_active=yes mock_enabled=yes fake_pid=23
}
fail() { echo "FAIL $* (line ${BASH_LINENO[1]})" >&2; exit 1; }
expect() { "$@" || fail "$*"; }
reject() { if ( "$@" ); then fail "unexpected success: $*"; fi; }
# Stub every external operation on the tested paths.
systemctl() {
  echo "$*" >>"$trace"
  case $1 in
    show) if [[ $3 == MainPID ]]; then echo "$fake_pid"; fi ;;
    is-active) [[ $2 == --quiet ]] || { if [[ $mock_active == yes ]]; then echo active; else echo inactive; fi; }
      [[ $mock_active == yes ]] ;;
    is-enabled) [[ $mock_enabled == yes ]] ;;
    is-failed) return 1 ;;
    restart) [[ ${reject_restart:-no} == no ]] ;;
  esac
}
journalctl() { printf 'server up and running\nFATAL bind failed\n'; }
sleep() { :; }
ss() {
  local address='*'
  if [[ ${3##*:} == 18443 || ${3##*:} == 18080 ]]; then address=127.0.0.1; fi
  echo "LISTEN 0 0 $address:${3##*:} *:* users:((\"core\",pid=$fake_pid,fd=9))"
}
gen_uuid() { echo 11111111-1111-4111-a111-111111111111; }
gen_ss_password() { echo AAAAAAAAAAAAAAAAAAAAAA==; }
sb_bin() { echo "$PWD/sing-box"; }
install() { cp "${@: -2:1}" "${@: -1}"; }
id() { return 1; }
install_shortcut() { :; }
remove_sb_files() { echo remove-sb >>"$trace"; }
remove_hy_files() { echo remove-hy >>"$trace"; }
ufw_active() { return 1; }
install_deps() { :; }
check_os() { :; }
warn_firewall() { :; }
show_share() { :; }
curl() { return 1; }
dig() { return 1; }
dpkg() { return 1; }
sysctl() { return 1; }
check_clock_sync() { :; }

health() {
  HY_TCP_MASQ=no
  reject_restart=yes
  reject restart_and_verify_hy
  reject_restart=no
  mock_active=no
  reject restart_and_verify_hy
  echo old >"$HY_CONF"
  expect save_state
  reject show_status
  mock_active=yes
  ss() { echo 'UNCONN 0 0 *:443 *:* users:(("hysteria",pid=234,fd=9))'; }
  reject service_ready "$HY_SERVICE"
  ss() { echo "UNCONN 0 0 *:443 *:* users:((\"hysteria\",pid=$fake_pid,fd=9))"; }
  expect restart_and_verify_hy
  sleep() { fake_pid=24; }
  reject restart_and_verify_hy
  sleep() { :; }
  VL_ENABLED=yes VL_MASQ_MODE=hy2
  reject service_ready "$HY_SERVICE"
  ss() { echo "LISTEN 0 0 127.0.0.1:${3##*:} *:* users:((\"core\",pid=$fake_pid,fd=9))"; }
  expect service_ready "$HY_SERVICE"
  SS_ENABLED=yes SS_PORT=8443
  expect service_ready "$SB_SERVICE"
  ss() { [[ $2 == -tlnp ]] && echo "LISTEN 0 0 *:443 *:* users:((\"core\",pid=$fake_pid,fd=9))"; }
  reject service_ready "$SB_SERVICE"
  SS_ENABLED=no
  ss() { echo 'LISTEN 0 0 *:443 *:* users:(("other",pid=25,fd=9))'; }
  reject service_ready "$SB_SERVICE"
  reject_restart=yes
  reject restart_and_verify_sb
}

dns() {
  ASSUME_YES=0
  confirm() { return 1; }
  expect same_address 2001:0DB8:0000:0:0:0:0:1 2001:db8::1
  expect same_address ::1 0:0:0:0:0:0:0:1
  reject same_address 2001:db8::1 2001:db8::2
  reject check_domain_dns example.org
  dig() { printf ';; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 1\nexample.org. 10 IN A 192.0.2.1\n'; }
  expect check_domain_dns example.org
  resolve() { if [[ $2 == A ]]; then echo 192.0.2.2; else echo 2001:db8::1; fi; }
  reject check_domain_dns example.org
  resolve() { if [[ $2 == A ]]; then printf '192.0.2.1\n192.0.2.2\n'; fi; }
  reject check_domain_dns example.org
  resolve() { if [[ $2 == AAAA ]]; then printf '2001:db8::1\n2001:db8::2\n'; fi; }
  reject check_domain_dns example.org
  resolve() { if [[ $2 == A ]]; then echo 192.0.2.1; else return 1; fi; }
  reject check_domain_dns example.org
}

ports() {
  ss() { :; }
  SS_ENABLED=yes SS_PORT=8443 OPT_VL_PORT=8443 OPT_PORT=8443
  reject collect_vl_port install
  reject collect_shared_port
  reject collect_hy_port install
  SS_ENABLED=no
  ss() { echo 'LISTEN 0 0 *:8443 *:* users:(("sing-box",pid=333,fd=9))'; }
  reject collect_vl_port install
  port_users_except() { echo busy; }
  reject ensure_local_port
  reject ensure_socks_port
  reject gen_random_ss_port
  port_users_except() { if [[ $2 == 18443 ]]; then echo busy; fi; }
  expect ensure_local_port
  expect test "$HY_LOCAL_PORT" = 18444
}

state_roundtrip() {
  HY_NAME=$'spaces & \\quotes\\n\nsecond line'
  expect save_state
  HY_NAME=""
  expect load_state
  expect test "$HY_NAME" = $'spaces & \\quotes\\n\nsecond line'
  expect cmp -s "$STATE_FILE" <(render_state)
  expect test "$INSTALLED_VERSION" = "$SCRIPT_VERSION"
}

migration() {
  touch "$LEGACY_HY_STATE" "$LEGACY_HY2_SHORTCUT" "$HY_CONF"
  version_state() { echo current; }
  detect_installed_version() { echo 1.3.1; }
  ( save_state() { return 1; }; reject adopt_installation ) || fail migration
  expect test -f "$LEGACY_HY_STATE"
  expect test -f "$LEGACY_HY2_SHORTCUT"
  ( save_state() { mkdir -p "$STATE_DIR"; echo bad >"$STATE_FILE"; }; reject adopt_installation ) || fail readback
  expect test -f "$LEGACY_HY_STATE"
  expect test ! -e "$STATE_FILE"
  expect adopt_installation
  expect test ! -e "$LEGACY_HY_STATE"
  expect test -f "$STATE_FILE"
}

buffers() {
  sysctl() {
    if [[ $1 == -p ]]; then return 0; fi
    if [[ $2 == net.core.rmem_max ]]; then echo 33554432
    elif [[ -f $HY_SYSCTL_FILE ]]; then echo 16777216
    else echo 212992; fi
  }
  expect tune_hy_sysctl
  expect grep -q 'rmem_max = 33554432' "$HY_SYSCTL_FILE"
  expect grep -q 'wmem_max = 16777216' "$HY_SYSCTL_FILE"
  sysctl() { if [[ $1 == -n ]]; then echo 1024; fi; }
  reject tune_hy_sysctl
}

baseline() {
  VL_ENABLED=yes VL_MASQ_MODE=hy2 VL_UUID=11111111-1111-4111-a111-111111111111 VL_PRIVATE_KEY=priv VL_PUBLIC_KEY=pub VL_SHORT_ID=abcd
  echo hy-original >"$HY_CONF"
  echo sb-original >"$SB_CONF"
  expect save_state
  cp "$STATE_FILE" old-state
}
verify_original() {
  expect grep -qx hy-original "$HY_CONF"
  expect grep -qx sb-original "$SB_CONF"
  expect cmp old-state "$STATE_FILE"
}
scope() {
  baseline
  restart_and_verify_hy() { echo hy >>"$trace"; }
  restart_and_verify_sb() { echo sb >>"$trace"; }
  expect apply_changes hy --quiet-share
  expect grep -qx sb-original "$SB_CONF"
  reject grep -qx sb "$trace"
  expect grep -q '127.0.0.1:18443' "$HY_CONF"
  echo manual >"$HY_CONF"
  expect apply_changes vl --quiet-share
  expect grep -qx manual "$HY_CONF"
  expect grep -q '"server_port": 18443' "$SB_CONF"
  expect grep -qx sb "$trace"
  : >"$trace"
  expect apply_changes both --quiet-share
  expect test "$(grep -E '^(hy|sb)$' "$trace")" = $'hy\nsb'
  VL_PORT=8443
  : >"$trace"
  expect apply_changes both --quiet-share
  expect test "$(grep -E '^(hy|sb)$' "$trace")" = $'sb\nhy'
}
rollback() {
  baseline
  HY_DOMAIN=new.example.org
  restart_and_verify_hy() { return 0; }
  restart_and_verify_sb() { return 1; }
  reject apply_changes both --quiet-share
  verify_original
  expect grep -q "restart $HY_SERVICE" "$trace"
  expect grep -q "restart $SB_SERVICE" "$trace"
  : >"$trace"
  mock_active=no mock_enabled=no
  reject apply_changes both --install both --quiet-share
  verify_original
  reject grep -q '^restart ' "$trace"
  mock_active=yes
  : >"$trace"
  save_state() { return 1; }
  reject apply_changes hy --quiet-share
  verify_original
  reject grep -q "$SB_SERVICE" "$trace"
}
install_failure() {
  direct_port_users() { :; }
  collect_domain() { HY_DOMAIN=new.example.org; }
  collect_hy_masq() { :; }
  print_install_summary() { :; }
  restart_and_verify_hy() { return 1; }
  mock_active=no mock_enabled=no
  reject do_install_hy
  expect test ! -e "$HY_CONF"
  expect test ! -e "$STATE_FILE"
  expect test ! -e "$SB_CONF"
  HY_ENABLED=yes
  echo hy-original >"$HY_CONF"
  expect save_state
  cp "$STATE_FILE" old-state
  mock_active=yes mock_enabled=yes
  reject do_install_hy
  expect grep -qx hy-original "$HY_CONF"
  expect cmp old-state "$STATE_FILE"
  expect test ! -e "$SB_CONF"
  baseline
  reject do_install_both
  verify_original
  write_sb_config() { echo write-error >>"$trace"; return 1; }
  reject do_install_vl
  expect grep -q write-error "$trace"
  : >"$trace"
  verify_original
  reject do_install_ss
  expect grep -q write-error "$trace"
  verify_original
  backup_configs() { return 1; }
  reject do_install_hy
  verify_original
}
update_failure() {
  baseline
  cp "$HY_BIN" expected
  upgrade_direct_core() {
    if [[ $1 == hy ]]; then echo broken >"$HY_BIN"; echo broken >"$HY_CONF"
    else echo broken >"$(sb_bin)"; echo broken >"$SB_CONF"; fi
  }
  restart_and_verify_hy() { cmp -s "$HY_BIN" expected; }
  restart_and_verify_sb() { cmp -s "$(sb_bin)" expected; }
  reject do_update_hy
  expect cmp "$HY_BIN" expected
  reject do_update_sb
  expect cmp "$(sb_bin)" expected
  verify_original
}
cert_failure() {
  touch "$HY_CONF"
  certpath=$HY_ACME_DIR/certificates/issuer/$HY_DOMAIN
  mkdir -p "$certpath"
  echo valid >"$certpath/old.crt"
  restart_and_verify_hy() {
    if [[ -f $certpath/old.crt ]]; then echo restored >>"$trace"; return 0; fi
    mkdir -p "$certpath"
    echo bad >"$certpath/bad.crt"
    return 1
  }
  expect save_state
  reject reissue_cert
  expect grep -qx valid "$certpath/old.crt"
  expect test ! -e "$certpath/bad.crt"
  expect grep -q restored "$trace"
}
reporting() {
  baseline
  VL_MASQ_MODE=external
  expect build_hy_mgr
  reject grep -q '127.0.0.1:18443' <<<"${MENU_TXT[*]}"
  VL_MASQ_MODE=hy2 OPT_ADDR=192.0.2.1
  reject collect_vl_addr
  OUT_ENABLED=yes OUT_SERVER=example.net OUT_PORT=8443
  expect save_state
  check_landing_reachability() { return 1; }
  reject do_outbound_status
}
install_success() {
  direct_port_users() { :; }
  collect_domain() { HY_DOMAIN=live.example.org; }
  collect_hy_masq() { :; }
  print_install_summary() { :; }
  gen_reality_keypair() { VL_PRIVATE_KEY=private VL_PUBLIC_KEY=public VL_SHORT_ID=abcd; }
  tune_hy_sysctl() { :; }
  mock_active=no mock_enabled=no
  restart_and_verify_hy() { echo "hy $1" >>"$trace"; }
  restart_and_verify_sb() { echo "sb $1" >>"$trace"; }
  expect do_install_hy
  expect grep -q 'HY_ENABLED=yes' "$STATE_FILE"
  expect grep -q 'listenHTTPS: ":443"' "$HY_CONF"
  expect test ! -e "$SB_CONF"
  expect grep -qx 'hy enable' "$trace"
  mock_active=yes mock_enabled=yes
  : >"$trace"
  expect do_install_vl
  expect grep -qx 'sb enable' "$trace"
  expect grep -qx 'hy preserve' "$trace"
  expect grep -q '127.0.0.1:18443' "$HY_CONF"
  expect grep -q '"server_port": 18443' "$SB_CONF"
  : >"$trace"
  OPT_VL_PORT=8443
  expect modify_vl_port
  expect grep -q 'listenHTTPS: ":443"' "$HY_CONF"
  expect grep -q '"server_port": 443' "$SB_CONF"
  expect test "$(grep -E '^(hy|sb) ' "$trace")" = $'sb preserve\nhy preserve'
  : >"$trace"
  OPT_VL_PORT=2053
  expect modify_vl_port
  reject grep -q '^hy ' "$trace"
  mock_active=no
  : >"$trace"
  expect apply_changes both --quiet-share
  reject grep -Eq '^(hy|sb) ' "$trace"
}

cdn_transaction() {
  baseline
  CDN_ENABLED=yes CDN_DOMAIN=cdn.example.org
  mkdir -p "$CDN_DIR"
  echo original >"$CDN_CONF"
  expect save_state
  cp "$STATE_FILE" old-state
  write_cdn_config() { echo candidate >"$CDN_CONF"; }
  restart_and_verify_cdn() { echo cdn >>"$trace"; }
  check_cdn_connection() { return 1; }
  reject apply_changes cdn --check-cdn-edge --quiet-share
  expect grep -qx original "$CDN_CONF"
  reject grep -q "$HY_SERVICE" "$trace"
  reject grep -q "$SB_SERVICE" "$trace"
  verify_original
  OUT_ENABLED=yes OUT_SERVER=example.net OUT_PORT=2083 CDN_EGRESS=shared
  restart_and_verify_hy() { return 0; }
  restart_and_verify_sb() { return 1; }
  reject apply_outbound_changes yes
  expect grep -qx original "$CDN_CONF"
  verify_original
  restart_and_verify_sb() { return 0; }
  expect apply_outbound_changes yes
  expect grep -qx candidate "$CDN_CONF"
  expect grep -q 'CDN_EGRESS=shared' "$STATE_FILE"
  expect grep -q '127.0.0.1:18080' "$HY_CONF"
  expect grep -q '"tag": "hy2-socks-in"' "$SB_CONF"
}

update_success() {
  baseline
  upgrade_direct_core() { echo new >>"$trace"; }
  restart_and_verify_hy() { echo validated >>"$trace"; }
  restart_and_verify_sb() { echo validated >>"$trace"; }
  expect do_update_hy
  expect do_update_sb
  expect test "$(grep -c validated "$trace")" = 2
  expect test "$(grep -c new "$trace")" = 2
  verify_original
}

uninstall_scope() {
  baseline
  collect_sni() { VL_SNI=test.example.org; }
  restart_and_verify_sb() { return 1; }
  reject do_uninstall_hy
  verify_original
  reject grep -q remove-hy "$trace"
  restart_and_verify_sb() { echo sb >>"$trace"; }
  expect do_uninstall_hy
  expect test "$(grep -cx sb "$trace")" = 1
  expect grep -qx remove-hy "$trace"
  expect grep -qx VL_MASQ_MODE=external "$STATE_FILE"
  HY_ENABLED=yes HY_DOMAIN=example.org
  baseline
  restart_and_verify_hy() { return 1; }
  reject do_uninstall_vl
  verify_original
  reject grep -q remove-sb "$trace"
  restart_and_verify_hy() { echo hy >>"$trace"; }
  expect do_uninstall_vl
  expect grep -qx remove-sb "$trace"
  expect grep -qx VL_ENABLED=no "$STATE_FILE"
  expect grep -q 'listenHTTPS: ":443"' "$HY_CONF"
}

incomplete_recovery() {
  baseline
  expect show_status
  mv "$SB_CONF" "$SB_CONF.away"
  reject show_status
  mv "$SB_CONF.away" "$SB_CONF"
  upgrade_direct_core() { echo broken >"$HY_BIN"; return 1; }
  restart_and_verify_hy() { return 1; }
  reject do_update_hy
  expect test -f "$PWD"/.nodectl-update.*/previous
  expect cmp "$HY_BIN" "$PWD"/.nodectl-update.*/previous
}

for suite in uninstall_scope incomplete_recovery install_success cdn_transaction update_success health dns ports state_roundtrip migration buffers scope rollback install_failure update_failure cert_failure reporting; do
  if (test_setup "$suite"; "$suite") >"$root/log" 2>&1; then
    if grep -Eq 'unbound variable|command not found|No such file|syntax error' "$root/log"; then cat "$root/log"; exit 1; fi
    echo "PASS $suite"
  else
    cat "$root/log" >&2
    echo "FAIL $suite" >&2
    exit 1
  fi
done
