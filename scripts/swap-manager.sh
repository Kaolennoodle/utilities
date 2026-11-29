#!/usr/bin/env bash
# Linux 本机 swap 管理工具

info() { printf '[INFO] %s\n' "$*"; }
err() { printf '[ERROR] %s\n' "$*" >&2; return 1; }
is_root() { (( EUID == 0 )); }

read_active() {
  awk -v path="$SWAP_FILE" 'NR > 1 && $1 == path && $2 == "file" { print $3; exit }' "$PROC_SWAPS"
}

read_autostart() {
  local fstab=${1:-$FSTAB} state
  if [[ ! -L $fstab && -f $fstab && -r $fstab ]] && state=$(awk -v path="$SWAP_FILE" -v entry="$FSTAB_ENTRY" '
    $1 == path { matches++; if ($0 == entry) managed++ }
    END {
      if (!matches) print "off"
      else if (matches == 1 && managed == 1) print "on"
      else print "conflict"
    }
  ' "$fstab"); then
    printf '%s\n' "$state"
  else
    printf 'unknown\n'
  fi
}

safe_state_dir() {
  [[ ! -L $STATE_DIR && -d $STATE_DIR && $(stat -c '%u:%a' -- "$STATE_DIR") == 0:700 ]]
}

load_state() {
  ACTIVE_KIB=$(read_active) || { err "无法读取 $PROC_SWAPS"; return 1; }
  BOOT_STATE=$(read_autostart)
  FILE_STATE=absent
  FILE_BYTES=
  if ! is_root; then
    FILE_STATE=unknown
  elif [[ -e $STATE_DIR || -L $STATE_DIR ]]; then
    if ! safe_state_dir; then
      FILE_STATE=conflict
    elif [[ -e $SWAP_FILE || -L $SWAP_FILE ]]; then
      local metadata
      if [[ ! -L $SWAP_FILE && -f $SWAP_FILE ]] &&
        metadata=$(stat -c '%u:%a:%h:%s' -- "$SWAP_FILE") && [[ $metadata == 0:600:1:* ]] &&
        [[ $(blkid -p -s TYPE -o value -- "$SWAP_FILE" 2>/dev/null) == swap ]]; then
        FILE_STATE=ready
        FILE_BYTES=${metadata##*:}
      else
        FILE_STATE=conflict
      fi
    fi
  fi
}

format_size() { awk -v kib="$1" 'BEGIN { printf "%.2f MiB", kib / 1024 }'; }

file_label() {
  if [[ -n $ACTIVE_KIB ]]; then
    printf '已启用（%s）' "$(format_size "$ACTIVE_KIB")"
    if [[ $FILE_STATE == conflict ]]; then printf '，路径或文件属性异常'; fi
  else
    case $FILE_STATE in
      absent) printf '未创建' ;;
      ready) printf '已停用（%s 文件大小）' "$(format_size "$((FILE_BYTES / 1024))")" ;;
      conflict) printf '路径或文件属性异常' ;;
      unknown) printf '未启用（用 sudo 查看文件）' ;;
    esac
  fi
}

boot_label() {
  case $BOOT_STATE in
    on) printf '是' ;;
    off) printf '否' ;;
    conflict) printf 'fstab 条目冲突' ;;
    unknown) printf '无法读取 fstab' ;;
  esac
}

show_usage_bars() {
  local indent=${1:-} color=0 meminfo=$PROC_MEMINFO disk_path=$STATE_DIR disk_info
  if [[ -t 1 && ${TERM:-dumb} != dumb && -z ${NO_COLOR:-} ]]; then color=1; fi
  [[ -r $meminfo ]] || meminfo=/dev/null
  if [[ ! -d $disk_path || -L $disk_path ]]; then disk_path=${STATE_DIR%/*}; fi
  disk_info=$(LC_ALL=C df -k --output=used,size,avail -- "$disk_path" 2>/dev/null) || disk_info=''
  disk_info=${disk_info#*$'\n'}
  disk_info=${disk_info%%$'\n'*}

  LC_ALL=C awk -v indent="$indent" -v color="$color" -v disk_info="$disk_info" '
    function capacity(kib, units, unit) {
      split("KiB MiB GiB TiB PiB EiB", units, " ")
      for (unit = 1; kib >= 1024 && unit < 6; unit++) kib /= 1024
      return sprintf(unit == 1 ? "%.0f %s" : "%.1f %s", kib, units[unit])
    }
    function bar(label, used, total, extra, percent, filled, start, end) {
      if (used < 0) used = 0
      if (used > total) used = total
      percent = total > 0 ? int(100 * used / total) : 0
      filled = int(16 * percent / 100)
      if (used > 0 && filled == 0) filled = 1
      if (color && filled) {
        start = percent >= 90 ? "\033[31m" : (percent >= 75 ? "\033[33m" : "\033[32m")
        end = "\033[0m"
      }
      printf "%s%s [%s%s%s%s] %3d%%  %s / %s%s\n", indent, label,
        start, substr("||||||||||||||||", 1, filled), end, substr("................", 1, 16 - filled),
        percent, capacity(used), capacity(total), extra
    }
    function unavailable(label) { printf "%s%s  用量不可用\n", indent, label }

    $2 !~ /^[0-9]+$/ { next }
    $1 == "MemTotal:"     { mem_total = $2 }
    $1 == "MemAvailable:" { mem_available = $2 }
    $1 == "MemFree:"      { mem_free = $2 }
    $1 == "Buffers:"      { buffers = $2 }
    $1 == "Cached:"       { cached = $2 }
    $1 == "SReclaimable:" { reclaimable = $2 }
    $1 == "Shmem:"        { shared = $2 }
    $1 == "SwapTotal:"    { swap_total = $2 }
    $1 == "SwapFree:"     { swap_free = $2 }

    END {
      if (mem_available == "" && mem_free != "") {
        mem_available = mem_free + buffers + cached + reclaimable - shared
      }
      if (mem_total > 0 && mem_available != "") bar("内存", mem_total - mem_available, mem_total, "")
      else unavailable("内存")

      if (swap_total != "" && swap_free != "") bar("Swap", swap_total - swap_free, swap_total, "")
      else unavailable("Swap")

      split(disk_info, disk)
      if (disk[1] ~ /^[0-9]+$/ && disk[2] ~ /^[0-9]+$/ && disk[2] > 0 && disk[3] ~ /^-?[0-9]+$/) {
        bar("磁盘", disk[1], disk[2], "  可用 " capacity(disk[3] > 0 ? disk[3] : 0))
      } else unavailable("磁盘")
    }
  ' "$meminfo"
}

show_status() {
  load_state || return 1
  printf '受管文件: %s\n状态: %s\n开机自动启用: %s\n\n' "$SWAP_FILE" "$(file_label)" "$(boot_label)"
  show_usage_bars
  printf '\n本机活动 swap（容量和用量单位为 KiB）\n'
  awk '{ print } END { if (NR == 1) print "（无）" }' "$PROC_SWAPS" || err "无法读取 $PROC_SWAPS"
}

with_lock() (
  is_root || { err '此操作需要 root 权限，请使用 sudo 运行'; return 1; }
  command -v flock >/dev/null || { err '未找到 flock，请安装 util-linux'; return 1; }
  umask 077
  if [[ ! -e $STATE_DIR && ! -L $STATE_DIR ]]; then
    mkdir -m 700 -- "$STATE_DIR" 2>/dev/null || [[ -d $STATE_DIR ]] || { err "无法创建目录 $STATE_DIR"; return 1; }
  fi
  safe_state_dir || { err "$STATE_DIR 必须是 root 所有、权限为 700 的目录"; return 1; }
  exec 9<"$STATE_DIR" || return 1
  flock -n 9 || { err '另一个 swap 管理操作正在运行'; return 1; }
  load_state || return 1
  "$@"
)

need_file() {
  case $FILE_STATE in
    ready) return 0 ;;
    absent) err '尚未创建受管 swap 文件' ;;
    *) err "无法安全管理 ${SWAP_FILE}，请检查文件类型、签名、属主及权限" ;;
  esac
}

confirm_change() {
  local answer
  (( ASSUME_YES )) && return 0
  [[ -t 0 ]] || { err '此操作需要确认，请在交互终端运行或传入 --yes'; return 1; }
  printf '%s [y/N]: ' "$1"
  if ! read -r answer || [[ ! $answer =~ ^[Yy]$ ]]; then
    info '已取消'
    return 1
  fi
}

valid_size() {
  [[ $1 =~ ^[1-9][0-9]{0,11}$ ]] || err '容量须为正整数 MiB，最多 12 位，且不能有前导零'
}

allocate_swap() {
  local file=$1 size=$2 filesystem available
  filesystem=$(stat -f -c '%T' -- "$STATE_DIR") || { err '无法识别 swap 文件所在的文件系统'; return 1; }
  available=$(LC_ALL=C df -k --output=avail -- "$STATE_DIR" | awk 'NR == 2 { print $1 }')
  [[ $available =~ ^[0-9]+$ ]] || { err '无法读取可用磁盘空间'; return 1; }
  (( size * 1024 <= available )) || { err "磁盘空间不足，需要 ${size} MiB 可用空间存放新文件"; return 1; }
  case $filesystem in
    ext2/ext3|xfs)
      dd if=/dev/zero of="$file" bs=1M count="$size" conv=fsync status=progress && mkswap -- "$file" ;;
    btrfs)
      command -v btrfs >/dev/null || { err 'Btrfs 上创建 swap 文件需要 btrfs-progs 6.1 或更新版本'; return 1; }
      btrfs filesystem mkswapfile --size "$((size * 1048576))" "$file" &&
        chmod -- 600 "$file" && btrfs inspect-internal map-swapfile "$file" >/dev/null ;;
    *) err "当前文件系统不在支持范围内：${filesystem}（支持 ext2/ext3/ext4、XFS 和 Btrfs）" ;;
  esac
}

start_swap() { swapon -- "$SWAP_FILE" || err "启用 $SWAP_FILE 失败"; }
stop_swap() { swapoff -- "$SWAP_FILE" || err "停用 $SWAP_FILE 失败，请检查可用内存"; }

write_autostart() (
  local desired=$1 backup stage mode
  [[ ! -L $FSTAB && -f $FSTAB ]] || { err "$FSTAB 必须是普通文件"; return 1; }
  backup=$(mktemp "$FSTAB.swap-manager.bak.XXXXXXXX") || return 1
  if ! cp --preserve=all -- "$FSTAB" "$backup"; then
    rm -f -- "$backup"
    err "无法备份 $FSTAB"
    return 1
  fi
  mode=$(read_autostart "$backup")
  if [[ $mode == "$desired" ]]; then rm -f -- "$backup"; return 0; fi
  if [[ $mode != on && $mode != off ]]; then
    rm -f -- "$backup"
    err "$FSTAB 无法读取或存在冲突条目"
    return 1
  fi
  info "已备份 $FSTAB 至 $backup"
  stage=$(mktemp "$FSTAB.swap-manager.XXXXXXXX") || return 1
  trap 'rm -f -- "$stage"' EXIT
  trap 'exit 1' HUP INT TERM
  if ! cp --preserve=all -- "$backup" "$stage" ||
    ! awk -v entry="$FSTAB_ENTRY" -v desired="$desired" '
      $0 != entry { print }
      END { if (desired == "on") print entry }
    ' "$backup" > "$stage" ||
    ! cmp -s -- "$backup" "$FSTAB" ||
    ! mv -fT -- "$stage" "$FSTAB"; then
    err "更新 $FSTAB 失败，未替换原文件"
    return 1
  fi
)

# 替换前保留旧文件。新文件启用失败时，用原路径和原启用状态回滚。
restore_swap_file() {
  local current
  if [[ -e $work/previous ]]; then
    if [[ $SWAP_FILE -ef $work/previous ]]; then
      rm -- "$work/previous" || return 1
    else
      current=$(read_active) || return 1
      [[ -z $current ]] || stop_swap || return 1
      mv -fT -- "$work/previous" "$SWAP_FILE" || return 1
      info '已恢复原 swap 文件'
    fi
  elif [[ $action == create && ! -e $work/new && -f $SWAP_FILE ]]; then
    current=$(read_active) || return 1
    [[ -z $current ]] || stop_swap || return 1
    rm -- "$SWAP_FILE" || return 1
    info '已清理未完成创建的 swap 文件'
  fi
  if [[ -n $was_active ]]; then
    current=$(read_active) || return 1
    if [[ -z $current ]]; then
      start_swap || return 1
      info '已恢复原 swap 的启用状态'
    fi
  fi
}

finish_file_change() {
  local result=$1
  trap '' HUP INT TERM
  if (( changing && ! committed )); then
    # 删除时 fstab 的原子替换是最后一步。若此后收到信号，保留已提交的删除。
    if [[ $action != delete || $BOOT_STATE != on || -e $SWAP_FILE || $(read_autostart) != off ]]; then
      if ! restore_swap_file; then
        err "未能完整恢复 swap，请检查 $SWAP_FILE 和临时目录 $work"
        exit 1
      fi
    fi
  fi
  rm -rf -- "$work" || { err "无法清理临时目录 $work"; exit 1; }
  exit "$result"
}

change_file() (
  local action=$1 size=${2:-} work was_active=$ACTIVE_KIB changing=0 committed=0
  work=$(mktemp -d "$STATE_DIR/.swap.XXXXXXXX") || return 1
  trap 'finish_file_change "$?"' EXIT
  trap 'exit 1' HUP INT TERM
  if [[ $action != delete ]]; then
    allocate_swap "$work/new" "$size" || { err '准备新 swap 文件失败'; return 1; }
  fi

  changing=1
  [[ -z $was_active ]] || stop_swap || return 1
  case $action in
    delete)
      mv -T -- "$SWAP_FILE" "$work/previous" || { err '无法移除 swap 文件'; return 1; }
      [[ $BOOT_STATE != on ]] || write_autostart off || return 1
      ;;
    create|resize)
      if [[ $action == resize ]]; then
        ln -T -- "$SWAP_FILE" "$work/previous" || { err '无法保留原 swap 文件'; return 1; }
      fi
      mv -fT -- "$work/new" "$SWAP_FILE" || { err '无法部署新 swap 文件'; return 1; }
      if [[ $action == create || -n $was_active ]]; then start_swap || return 1; fi
      ;;
  esac
  committed=1
)

create_swap() {
  [[ $FILE_STATE == absent && -z $ACTIVE_KIB ]] || { err "受管路径已有文件或正在使用：$SWAP_FILE"; return 1; }
  [[ $BOOT_STATE != conflict ]] || { err "$FSTAB 存在受管路径的冲突条目"; return 1; }
  change_file create "$1" && info "已创建并启用 ${1} MiB swap 文件"
}

resize_swap() {
  need_file || return 1
  if (( FILE_BYTES == $1 * 1048576 )); then info '容量相同，未修改'; return 0; fi
  confirm_change "将替换 swap 文件为 ${1} MiB。若当前已启用，需要先停用并将其中的数据迁回内存或其他 swap。继续？" || return 1
  change_file resize "$1" && info "已将 swap 文件调整为 ${1} MiB"
}

enable_swap() {
  need_file || return 1
  if [[ -n $ACTIVE_KIB ]]; then info 'swap 已启用，未修改'; return 0; fi
  start_swap && info '已启用 swap'
}

disable_swap() {
  need_file || return 1
  if [[ -z $ACTIVE_KIB ]]; then info 'swap 已停用，未修改'; return 0; fi
  confirm_change '将停用当前 swap，并将其中的数据迁回内存或其他 swap。继续？' || return 1
  stop_swap && info '已停用 swap'
}

delete_swap() {
  need_file || return 1
  [[ $BOOT_STATE == on || $BOOT_STATE == off ]] || { err "请先处理 $FSTAB 的读取问题或冲突条目"; return 1; }
  confirm_change '将停用并删除 swap 文件，同时移除它的开机自动启用配置。继续？' || return 1
  change_file delete && info '已删除 swap 文件'
}

set_autostart() {
  local desired=$1
  if [[ $desired == on ]]; then need_file || return 1; fi
  if [[ $BOOT_STATE == "$desired" ]]; then info '开机自动启用设置相同，未修改'; return 0; fi
  write_autostart "$desired" || return 1
  if [[ $desired == on ]]; then info '已配置开机自动启用'; else info '已取消开机自动启用'; fi
}

menu_create() {
  local size
  read -r -p '文件大小（MiB）: ' size || return 1
  valid_size "$size" && with_lock create_swap "$size"
}

menu_resize() {
  local size
  read -r -p '新文件大小（MiB）: ' size || return 1
  valid_size "$size" && with_lock resize_swap "$size"
}

menu_enable() { with_lock enable_swap; }
menu_disable() { with_lock disable_swap; }
menu_delete() { with_lock delete_swap; }
menu_boot_on() { with_lock set_autostart on; }
menu_boot_off() { with_lock set_autostart off; }

menu_section() { MENU_KIND+=(sec); MENU_FN+=(""); MENU_TXT+=("$1"); }
menu_item() { MENU_KIND+=("$1"); MENU_FN+=("$2"); MENU_TXT+=("$3"); }

build_main() {
  MENU_KIND=() MENU_FN=() MENU_TXT=()
  menu_section '—— 常用 ——'
  menu_item act show_status '查看 swap 状态'
  if ! is_root; then return 0; fi

  if [[ ( $FILE_STATE == absent && -z $ACTIVE_KIB && $BOOT_STATE != conflict ) ||
    ( $FILE_STATE == ready && ( -z $ACTIVE_KIB || $BOOT_STATE == off || $BOOT_STATE == on ) ) ]]; then
    menu_section '—— 配置 ——'
    if [[ $FILE_STATE == absent ]]; then
      menu_item act menu_create '创建并启用 swap 文件'
    elif [[ -z $ACTIVE_KIB ]]; then
      menu_item act menu_enable '启用 swap（当前: 已停用）'
    fi
    if [[ $FILE_STATE == ready && $BOOT_STATE == off ]]; then
      menu_item act menu_boot_on '设置开机自动启用（当前: 否）'
    fi
    if [[ $BOOT_STATE == on ]]; then menu_item act menu_boot_off '取消开机自动启用（当前: 是）'; fi
  fi

  if [[ $FILE_STATE == ready ]]; then
    menu_section '—— 危险操作 ——'
    menu_item danger menu_resize "调整 swap 文件大小（当前: $(format_size "$((FILE_BYTES / 1024))")）"
    if [[ -n $ACTIVE_KIB ]]; then menu_item danger menu_disable '停用 swap（当前: 已启用）'; fi
    if [[ $BOOT_STATE == on || $BOOT_STATE == off ]]; then menu_item danger menu_delete '删除 swap 文件'; fi
  fi
}

menu_render() {
  local i n=0 color
  MENU_MAP=()
  clear 2>/dev/null || :
  if [[ $FILE_STATE == conflict ]]; then color=$'\033[31m'
  elif [[ -n $ACTIVE_KIB ]]; then color=$'\033[32m'
  elif [[ $FILE_STATE == ready ]]; then color=$'\033[31m'
  else color=$'\033[33m'
  fi
  printf '==============================================\n   Swap 管理工具 v%s\n' "$SCRIPT_VERSION"
  printf '   状态: %s● %s\033[0m   开机自动启用: %s\n' "$color" "$(file_label)" "$(boot_label)"
  if [[ $FILE_STATE == ready || -n $ACTIVE_KIB ]]; then printf '   路径: %s\n' "$SWAP_FILE"; fi
  show_usage_bars '   '
  if ! is_root; then printf '   \033[33m使用 sudo 运行可管理 swap 文件\033[0m\n'; fi
  printf '==============================================\n'
  for i in "${!MENU_KIND[@]}"; do
    if [[ ${MENU_KIND[i]} == sec ]]; then
      printf ' %s\n' "${MENU_TXT[i]}"
      continue
    fi
    n=$((n + 1))
    MENU_MAP[n]=$i
    if [[ ${MENU_KIND[i]} == danger ]]; then
      printf '  %2d. \033[31m%s\033[0m\n' "$n" "${MENU_TXT[i]}"
    else
      printf '  %2d. %s\n' "$n" "${MENU_TXT[i]}"
    fi
  done
  printf '%s\n' '----------------------------------------------' '   0. 退出' '=============================================='
}

menu_loop() {
  local choice idx message=''
  while :; do
    load_state || return 1
    build_main
    menu_render
    if [[ -n $message ]]; then printf '\033[33m[WARN]\033[0m 无效选项: %s\n' "$message"; message=''; fi
    read -r -p '请选择: ' choice || return 0
    choice=${choice//[[:space:]]/}
    case $choice in
      '') continue ;;
      0|q|Q) return 0 ;;
    esac
    idx=''
    if [[ $choice =~ ^[1-9][0-9]?$ ]]; then idx=${MENU_MAP[choice]:-}; fi
    if [[ -z $idx ]]; then message=$choice; continue; fi
    printf '\n'
    "${MENU_FN[idx]}"
    read -r -p '按回车继续... ' _ || return 0
  done
}

usage() {
  cat <<'EOF'
Swap 管理工具（Linux）

用法：bash swap-manager.sh [命令]
  menu                  打开交互菜单（默认）
  status                查看资源用量和本机 swap 状态
  create <MiB>          创建并立即启用 swap 文件
  resize <MiB> [--yes]  调整文件大小，保留当前的启用和开机设置
  enable                立即启用受管 swap 文件
  disable [--yes]       立即停用受管 swap 文件
  delete [--yes]        停用、删除文件并移除开机配置
  autostart on|off      设置开机是否启用，当前启用状态不变
  -h, --help            显示帮助

所有修改操作均需 root 权限。--yes 跳过危险操作的确认提示。
通过管道运行时，将命令放在 bash -s -- 之后。
EOF
}

main() {
  local action=${1:-menu} value ASSUME_YES=0
  SCRIPT_VERSION=1.1.0
  STATE_DIR=/var/lib/swap-manager
  SWAP_FILE=$STATE_DIR/swapfile
  PROC_MEMINFO=/proc/meminfo
  PROC_SWAPS=/proc/swaps
  FSTAB=/etc/fstab
  FSTAB_ENTRY="$SWAP_FILE none swap defaults,nofail 0 0 # swap-manager"

  if (( $# )); then shift; fi
  case $action in
    -h|--help|menu|status|enable|disable|delete) ;;
    create|resize)
      [[ $# -ge 1 ]] || { err "$action 需要文件大小（MiB），请查看 --help"; return 2; }
      value=$1
      shift
      ;;
    autostart)
      [[ $# -eq 1 && ( $1 == on || $1 == off ) ]] || { err '用法：autostart on|off'; return 2; }
      value=$1
      shift
      ;;
    *) err "未知命令：${action}，请查看 --help"; return 2 ;;
  esac
  case $action in
    resize|disable|delete)
      if [[ ${1:-} == --yes ]]; then ASSUME_YES=1; shift; fi
      ;;
  esac
  [[ $# -eq 0 ]] || { err "无法识别的参数：$*，请查看 --help"; return 2; }
  if [[ $action == -h || $action == --help ]]; then usage; return 0; fi
  [[ $(uname -s) == Linux ]] || { err '此脚本仅支持 Linux'; return 1; }
  if is_root && ! command -v blkid >/dev/null; then err '未找到 blkid，请安装 util-linux'; return 1; fi

  case $action in
    menu)
      [[ -t 0 && -t 1 ]] || { err '菜单需要交互式终端，请使用命令行子命令'; return 1; }
      menu_loop
      ;;
    status) show_status ;;
    create|resize) valid_size "$value" && with_lock "${action}_swap" "$value" ;;
    autostart) with_lock set_autostart "$value" ;;
    *) with_lock "${action}_swap" ;;
  esac
}

# 支持下载后运行及管道调用，加载函数时不执行 main。
if [[ -z ${BASH_SOURCE[0]:-} && ! -t 0 ]] && { : </dev/tty; } 2>/dev/null; then
  main "$@" </dev/tty
elif [[ -z ${BASH_SOURCE[0]:-} || ${BASH_SOURCE[0]} == "$0" ]]; then
  main "$@"
fi
