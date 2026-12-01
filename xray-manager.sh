#!/usr/bin/env bash
# xray-manager: the public CLI and compact Chinese terminal interface.
if (( BASH_VERSINFO[0] < 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] < 4) )); then
    if [[ -t 2 && -z ${NO_COLOR+x} && ${TERM:-dumb} != dumb ]]; then
        printf '\033[38;2;255;0;0m[错误] 需要 Bash 4.4 或更新版本，请运行 sh install.sh。\033[0m\n' >&2
    else
        printf '[错误] 需要 Bash 4.4 或更新版本，请运行 sh install.sh。\n' >&2
    fi
    exit 1
fi
XM_CODE_ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P) || exit 1
# Only fixed, adjacent library paths are loaded. State and user data are never sourced.
source "$XM_CODE_ROOT/lib/common.sh" || exit 1
source "$XM_CODE_ROOT/lib/state.sh" || exit 1
source "$XM_CODE_ROOT/lib/platform.sh" || exit 1
source "$XM_CODE_ROOT/lib/protocol.sh" || exit 1
XM_WORK_DIR=

xm_cleanup() {
    local status=$?
    state_exit_cleanup "$status"
    if [[ -n $XM_WORK_DIR && $XM_WORK_DIR == "$XM_ETC"/.work.* && -d $XM_WORK_DIR && ! -L $XM_WORK_DIR ]]; then rm -rf -- "$XM_WORK_DIR"; fi
    return "$status"
}
trap xm_cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

xm_help() {
    cat <<'HELP'
xray-manager — Xray 中文交互管理

用法：xy（或 bash xray-manager.sh） [--yes] <命令> [参数]
无参数：打开交互菜单；help：显示本帮助。

  install [v版本]                 安装，默认 v26.11.9；重复安装保留节点
  update-manager                 获取项目 main 的最新管理脚本（保留核心/节点）
  update-system                  更新当前 Debian/Alpine 软件包，需要确认或 --yes
  system-update-schedule status 查看系统包定时更新状态
  system-update-schedule set daily|weekly|monthly HH:MM
                                 按本机时区设置计划，需要确认或 --yes
  system-update-schedule disable 改为仅手动更新，需要确认或 --yes
  upgrade v版本                  指定核心版本升级，保留上一版供回退
  upgrade-extra                  更新已安装的历史节点辅助核心，需要确认或 --yes
  rollback                       切换到上一版核心
  list                           列出节点（不显示秘密）
  add vless-reality ID 名称 端口 地址 SNI TARGET [UUID 私钥 公钥 ShortID]
  add vless-xhttp ID 名称 端口 地址 SNI TARGET PATH MODE [UUID 私钥 公钥 ShortID] [参数JSON] [--enc none|auto|manual]
  add vless-xhttp-tls ID 名称 端口 地址 SNI PATH MODE 证书路径 私钥路径 [参数JSON] [--enc none|auto|manual]
  edit ID xhttp_options JSON      修改 XHTTP 传输参数，{} 恢复默认
  edit ID enc none|auto|manual    关闭、生成或从标准输入读取 ENC 参数对
  add shadowsocks ID 名称 端口 地址 [密码 [加密算法]]
  edit ID FIELD VALUE             修改匹配协议字段；keys PRIVATE PUBLIC
  edit ID tls CERT KEY [SNI]       同时替换 TLS 证书和私钥（私密 PEM 内嵌）
  route add ID [MODE [DOMAINS_JSON IPS_JSON]]  从标准输入读取上游链接；MODE 默认 all
  route delete ID                删除此节点的出站路由，恢复直连，需要确认
  route show ID                  输出此节点出站路由的脱敏 JSON 摘要
  add vless-ws ID 名称 端口 地址 SNI PATH 证书路径 私钥路径 [UUID]
  add socks5 ID 名称 端口 地址 [用户名 密码]
  add hysteria2 ID 名称 端口 地址 SNI 证书路径 私钥路径 [密码]（Xray）
  delete ID                      删除节点，需要确认或 --yes
  share ID                       显式输出含客户端秘密的分享链接
  service start|stop|restart|status|enable|disable
  schedule status|set HH:MM|disable 每日本机时区定时重启（停止的核心跳过）
  logs [main|extra|update|restart] [行数]
                                 显示指定日志；兼容 logs [行数]，默认主核心 80 行
  diagnose                       检查版本、配置和服务健康
  export /绝对路径/配置.json      导出全部节点/出站路由/TLS PEM（0600），拒绝覆盖
  backup                         export 的兼容别名
  import /绝对路径/配置.json      校验导入全部节点，保留核心版本，需要确认
  restore                        import 的兼容别名
  uninstall                      完全清除本项目及已记录且不共享的新增依赖

菜单回车接受默认值，:q 取消；地址回车自动探测公网 IP。
端口与地址由节点配置指定；首次安装不开放任何公网监听。
CLI 返回：0 成功，1 操作失败，2 参数错误或取消；中断 130/143。
出站路由按节点独立设置，仅支持 Xray 入站；all 全部经上游，rules 按域名/IP 分流，未命中直连。
可添加 REALITY、XHTTP、SS2022、VLESS(ws)、HY2、SOCKS5，均使用 Xray；历史辅助核心节点可继续管理和迁移。
升级/恢复会在原生校验及健康失败时回退；SIGKILL/断电需 diagnose 检查。
HELP
}
xm_usage_error() { xm_error "$*"; xm_info '运行 help 查看命令格式。'; return 2; }
xm_work_begin() {
    [[ -z $XM_WORK_DIR ]] || return 0
    XM_WORK_DIR=$(umask 077; mktemp -d "$XM_ETC/.work.XXXXXXXX") || return 1
}
xm_work_end() {
    if [[ -n $XM_WORK_DIR && $XM_WORK_DIR == "$XM_ETC"/.work.* && -d $XM_WORK_DIR && ! -L $XM_WORK_DIR ]]; then rm -rf -- "$XM_WORK_DIR"; fi
    XM_WORK_DIR=
}
xm_version_valid() { [[ $1 =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || { xm_error '版本格式必须为 v数字.数字.数字。'; return 2; }; }
xm_ready() {
    xm_require_root && xm_need_commands jq flock && platform_detect && xm_installed && xm_lock && state_validate "$XM_STATE" maintenance || return 1
    if [[ -e $XM_EXTRA_BIN ]]; then platform_extra_ensure || return 1; fi
}
xm_install_code() {
    local file
    [[ $XM_CODE_ROOT == "$XM_HOME" ]] && return 0
    for file in lib assets; do
        [[ ! -L $XM_HOME/$file ]] || return 1
        mkdir -p -- "$XM_HOME/$file" || return 1
        chmod 0750 "$XM_HOME/$file" || return 1
    done
    for file in xray-manager.sh install.sh lib/common.sh lib/state.sh lib/platform.sh lib/protocol.sh assets/xray-outbound.py assets/xray-manager.service assets/xray-manager.openrc assets/xray-manager.logrotate assets/xray-manager-restart.service assets/xray-manager-restart.timer assets/xray-manager-restart.openrc assets/xray-manager-restart.py assets/xray-manager-system-update.service assets/xray-manager-system-update.timer assets/xray-manager-system-update.openrc assets/xray-manager-system-update.py assets/xy assets/xray-manager-extra.service assets/xray-manager-extra.openrc; do
        [[ -f $XM_CODE_ROOT/$file ]] || { xm_error "程序文件缺失：$file"; return 1; }
        xm_atomic_copy "$XM_CODE_ROOT/$file" "$XM_HOME/$file" 0755 || return 1
    done
    if [[ -z $XM_ROOT ]]; then chown root:xray-manager "$XM_HOME/lib" "$XM_HOME/assets" || return 1; fi
}
xm_retire_trojan() {
    local bytes count backup
    [[ -f $XM_STATE && ! -L $XM_STATE ]] && xm_path_no_links "$XM_STATE" || return 1
    bytes=$(wc -c < "$XM_STATE") || return 1
    [[ $bytes =~ ^[[:space:]]*[0-9]+[[:space:]]*$ ]] && ((bytes <= 16777216)) || { xm_error '状态文件超过 16 MiB，拒绝自动清退。'; return 1; }
    # Legacy type is recognized only for removal. No legacy certificate, key,
    # password, configuration or sharing semantics are supported by this code.
    jq -e 'type=="object" and ((keys|sort)==["core_version","nodes","schema_version"]) and .schema_version==1 and (.core_version|type=="string" and test("^v[0-9]+\\.[0-9]+\\.[0-9]+$")) and (.nodes|type=="array" and all(type=="object" and (.type as $type|["trojan","vless-reality","vless-xhttp","shadowsocks","vless-ws","socks5","anytls","hysteria2","tuicv5"]|index($type)!=null)))' "$XM_STATE" >/dev/null 2>&1 || { xm_error '状态结构或节点类型未知，拒绝自动清退。'; return 1; }
    count=$(jq '[.nodes[]|select(.type=="trojan")]|length' "$XM_STATE") || return 1
    if ((count == 0)); then state_validate "$XM_STATE" maintenance; return $?; fi
    xm_work_begin || return 1
    jq '.nodes|=map(select(.type!="trojan"))' "$XM_STATE" > "$XM_WORK_DIR/state-retired.json" || return 1
    state_validate "$XM_WORK_DIR/state-retired.json" || return 1
    backup=$(umask 077; mktemp "$XM_ETC/trojan-retired-backup.XXXXXXXX") || return 1
    if ! cat "$XM_STATE" > "$backup" || ! chmod 0600 "$backup"; then rm -f -- "$backup"; xm_error '原状态私密备份失败，未清退节点。'; return 1; fi
    xm_info "已保存完整原状态私密备份：$backup（0600，包含秘密，请妥善保管）。"
    state_apply "$XM_WORK_DIR/state-retired.json" || { xm_error '清退失败，旧配置与运行状态由事务保留/恢复；未更新已安装脚本。'; return 1; }
    xm_info "已清退 $count 个不再支持的旧节点；保留其余节点与核心版本。"
}

# Repeat installation is a code/registration transaction even when entered
# directly through install.sh instead of the update-manager wrapper.
xm_install_refresh() (
    local refresh_extra=${1:-0} tmp file target index active=0 result=0 failed=0
    local old_lib=0 old_assets=0 lib_mode='' assets_mode='' lib_owner='' assets_owner=''
    local -a code_files=(xray-manager.sh install.sh lib/common.sh lib/state.sh lib/platform.sh lib/protocol.sh assets/xray-outbound.py assets/xray-manager.service assets/xray-manager.openrc assets/xray-manager.logrotate assets/xray-manager-restart.service assets/xray-manager-restart.timer assets/xray-manager-restart.openrc assets/xray-manager-restart.py assets/xray-manager-system-update.service assets/xray-manager-system-update.timer assets/xray-manager-system-update.openrc assets/xray-manager-system-update.py assets/xy assets/xray-manager-extra.service assets/xray-manager-extra.openrc)
    local -a targets=() existed=()
    [[ $refresh_extra == 0 || $refresh_extra == 1 ]] || return 2
    xm_path_no_links "$XM_HOME/lib" && xm_path_no_links "$XM_HOME/assets" || return 1
    if [[ -d $XM_HOME/lib ]]; then old_lib=1; lib_mode=$(stat -c %a "$XM_HOME/lib") || return 1; lib_owner=$(stat -c %u:%g "$XM_HOME/lib") || return 1; fi
    if [[ -d $XM_HOME/assets ]]; then old_assets=1; assets_mode=$(stat -c %a "$XM_HOME/assets") || return 1; assets_owner=$(stat -c %u:%g "$XM_HOME/assets") || return 1; fi
    tmp=$(umask 077; mktemp -d "$XM_ETC/.install-code.XXXXXXXX") || return 1
    _xm_install_finish() {
        result=$1
        trap - EXIT
        # Repeated signals must not interrupt restoration halfway through.
        trap '' INT TERM HUP
        if [[ $active == 1 ]]; then
            for ((index=0; index<${#targets[@]}; index++)); do
                target=${targets[index]}
                if ! xm_path_no_links "$target" || [[ -e $target && ! -f $target ]]; then failed=1; continue; fi
                if [[ ${existed[index]} == 1 ]]; then
                    # Copy the snapshot as data, preserving its original mode.
                    # Never source or execute any file from the backup.
                    local restore
                    restore=$(mktemp "${target%/*}/.xray-manager-restore.XXXXXXXX") || { failed=1; continue; }
                    if ! cp -p -- "$tmp/old/$index" "$restore" || ! mv -f -- "$restore" "$target"; then
                        rm -f -- "$restore"; failed=1
                    fi
                else
                    rm -f -- "$target" || failed=1
                fi
            done
            if [[ $old_lib == 1 ]]; then
                chmod "$lib_mode" "$XM_HOME/lib" || failed=1
                if [[ -z ${XM_ROOT:-} ]]; then chown "$lib_owner" "$XM_HOME/lib" || failed=1; fi
            elif [[ -d $XM_HOME/lib ]]; then rmdir -- "$XM_HOME/lib" 2>/dev/null || :; fi
            if [[ $old_assets == 1 ]]; then
                chmod "$assets_mode" "$XM_HOME/assets" || failed=1
                if [[ -z ${XM_ROOT:-} ]]; then chown "$assets_owner" "$XM_HOME/assets" || failed=1; fi
            elif [[ -d $XM_HOME/assets ]]; then rmdir -- "$XM_HOME/assets" 2>/dev/null || :; fi
            if [[ ${XM_INIT:-} == systemd && -z ${XM_ROOT:-} ]]; then systemctl daemon-reload || failed=1; fi
            if [[ $failed == 1 ]]; then
                xm_error "安装失败且管理代码/服务定义恢复不完整；私密备份保留于 $tmp。"
                return 1
            fi
            xm_error '安装失败，已恢复原管理代码与服务定义；核心及节点数据未由代码恢复步骤改写。'
        fi
        rm -rf -- "$tmp"
        return "$result"
    }
    trap '_xm_install_finish $?' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    trap 'exit 129' HUP
    mkdir "$tmp/new" "$tmp/new/lib" "$tmp/new/assets" "$tmp/old" || return 1
    # Validate and stage the entire source set before the first installed write.
    for file in "${code_files[@]}"; do
        xm_path_no_links "$XM_CODE_ROOT/$file" && [[ -f $XM_CODE_ROOT/$file ]] || { xm_error "程序文件缺失或不安全：$file"; return 1; }
        cp -- "$XM_CODE_ROOT/$file" "$tmp/new/$file" || return 1
        targets+=("$XM_HOME/$file")
    done
    # These operations only replace definitions; service running/enabled states
    # are not changed. Prefix sandbox paths so fixtures never inspect the host.
    targets+=("${XM_ROOT:-}$(_platform_main_service_path)" "${XM_ROOT:-}/etc/logrotate.d/xray-manager" "${XM_ROOT:-}/usr/local/bin/xy")
    if [[ $refresh_extra == 1 ]]; then targets+=("${XM_ROOT:-}$(_platform_extra_service_path)"); fi
    for ((index=0; index<${#targets[@]}; index++)); do
        target=${targets[index]}
        xm_path_no_links "$target" || return 1
        existed+=(0)
        if [[ -e $target ]]; then
            [[ -f $target ]] || { xm_error "安装目标不是普通文件：$target"; return 1; }
            if [[ -z ${XM_ROOT:-} && $(stat -c %u "$target") != 0 ]]; then xm_error "安装目标不属于 root：$target"; return 1; fi
            if ((index >= ${#code_files[@]})); then _platform_owned_file "$target" || { xm_error "注册文件不属于本项目：$target"; return 1; }; fi
            cp -p -- "$target" "$tmp/old/$index" || return 1
            existed[index]=1
        fi
    done
    # The installer and service helpers read one complete immutable staged set.
    XM_CODE_ROOT=$tmp/new
    _XM_PLATFORM_ASSETS=$tmp/new/assets
    active=1
    xm_install_code && platform_install_service || return 1
    if [[ $refresh_extra == 1 ]]; then platform_extra_install_service || return 1; fi
    platform_shortcut_install || return 1
    active=0
)

xm_install() {
    local version=${1:-$XM_DEFAULT_CORE_VERSION} refresh_extra=0
    (($# <= 1)) || { xm_usage_error 'install 最多接受一个版本参数。'; return 2; }
    xm_version_valid "$version" || return $?
    xm_require_root && platform_detect && platform_shortcut_preflight && platform_dependencies_snapshot && platform_dependencies && platform_prepare && xm_lock || return 1
    if [[ -f $XM_STATE ]]; then
        xm_installed || return 1
        if [[ -e $XM_EXTRA_BIN || -L $XM_EXTRA_BIN ]]; then
            platform_extra_ensure && platform_extra_preflight || return 1
            refresh_extra=1
        fi
        # Legacy node retirement has its own state transaction; code recovery
        # never overwrites node/core data or reverses that completed migration.
        xm_retire_trojan || return 1
        xm_install_refresh "$refresh_extra" || return $?
        xm_success "已安装核心 $(jq -r .core_version "$XM_STATE")；保留节点。更换核心请使用 upgrade。入口：xy。"
        return 0
    fi
    xm_work_begin || return 1
    platform_fetch_core "$version" "$XM_WORK_DIR/xray" || return 1
    state_empty "$version" > "$XM_WORK_DIR/state.json" || return 1
    xm_install_code && state_apply "$XM_WORK_DIR/state.json" "$XM_WORK_DIR/xray" || return 1
    if ! platform_install_service || ! xm_service_call enable || ! xm_service_call start || ! platform_health || ! platform_shortcut_install; then
        xm_service_call stop >/dev/null 2>&1 || true
        xm_service_call disable >/dev/null 2>&1 || true
        platform_remove_service >/dev/null 2>&1 || true
        rm -f -- "$XM_STATE" "$XM_CONFIG" "$XM_EXTRA_CONFIG" "$XM_BIN"
        xm_error '首次启动失败，已撤销服务和初始状态；可检查日志后重新 install。'; return 1
    fi
    xm_success "安装完成：核心 ${version}，无公网监听。入口：xy（或 bash $XM_HOME/xray-manager.sh）"
}
xm_upgrade() {
    (($# == 1)) || { xm_usage_error 'upgrade 需要显式指定 v版本。'; return 2; }
    xm_version_valid "$1" || return $?
    xm_ready && xm_work_begin || return 1
    if [[ $(jq -r '.core_version' "$XM_STATE") == "$1" ]]; then xm_info '已经是该核心版本。'; return 0; fi
    platform_fetch_core "$1" "$XM_WORK_DIR/xray" || return 1
    jq --arg version "$1" '.core_version=$version' "$XM_STATE" > "$XM_WORK_DIR/state.json" || return 1
    state_apply "$XM_WORK_DIR/state.json" "$XM_WORK_DIR/xray" || return 1
    xm_success "核心已切换至 ${1}，原运行状态已保留。"
}
xm_upgrade_extra() {
    (($# == 0)) || { xm_usage_error 'upgrade-extra 不接受参数。'; return 2; }
    xm_ready || return 1
    [[ -x $XM_EXTRA_BIN ]] || { xm_error '未安装历史节点辅助核心，无需升级。'; return 1; }
    xm_warning '将更新辅助核心至 sing-box 1.14.4；保留节点、主核心及原服务运行状态，失败时恢复旧辅助核心。'
    xm_confirm '确认升级辅助核心？' || return 2
    platform_extra_upgrade || return 1
    xm_success '辅助核心安全升级完成。'
}
xm_rollback() {
    (($# == 0)) || { xm_usage_error 'rollback 不接受参数。'; return 2; }
    xm_ready && xm_work_begin || return 1
    [[ -f $XM_HOME/bin/xray.previous && ! -L $XM_HOME/bin/xray.previous && -f $XM_ETC/core.previous-version && ! -L $XM_ETC/core.previous-version ]] || { xm_error '没有可回退的上一版核心。'; return 1; }
    local version
    version=$(cat "$XM_ETC/core.previous-version")
    xm_version_valid "$version" || return 1
    cp -- "$XM_HOME/bin/xray.previous" "$XM_WORK_DIR/xray" && chmod 0755 "$XM_WORK_DIR/xray" || return 1
    jq --arg version "$version" '.core_version=$version' "$XM_STATE" > "$XM_WORK_DIR/state.json" || return 1
    state_apply "$XM_WORK_DIR/state.json" "$XM_WORK_DIR/xray" || return 1
    xm_success "核心已回退至 ${version}。"
}
xm_list() {
    (($# == 0)) || { xm_usage_error 'list 不接受参数。'; return 2; }
    xm_ready || return 1
    jq -r 'if (.nodes|length)==0 then "尚无节点。选择添加节点开始配置。" else "ID\t名称\t协议\t端口\t地址", (.nodes[] | [.id,.name,.type,(.port|tostring),.address] | @tsv) end' "$XM_STATE"
}
xm_node_unique_secrets() {
    local node=$1 exclude=${2:-}
    jq -Rse --arg exclude "$exclude" --slurpfile state "$XM_STATE" '
      fromjson as $node | $state[0].nodes | map(select(.id!=$exclude)) | all(. as $old | ["uuid","private_key","public_key","short_id","password","username","path"] |
        all(. as $key | ($node[$key] == null or $old[$key] == null or $node[$key] != $old[$key])))
    ' <<< "$node" >/dev/null || { xm_error '随机密钥、凭据或 XHTTP 路径与已有节点冲突，请重新添加或更换输入。'; return 1; }
}
xm_menu_draft() {
    local attempts
    for ((attempts=0; attempts<16; attempts++)); do
        XM_MENU_NODE=$(protocol_new "$@") || return 1
        xm_node_unique_secrets "$XM_MENU_NODE" && return 0
    done
    xm_error '无法生成不冲突的随机凭据，请重试。'; return 1
}
# Newly created HY2 nodes use Xray; old untagged HY2 nodes keep their engine.
xm_hy2_core_ready() {
    local version
    version=$("$XM_BIN" version) || { xm_error '无法读取 Xray 版本，请先升级核心。'; return 1; }
    [[ $version =~ ^Xray[[:space:]]+([0-9]+\.[0-9]+\.[0-9]+) ]] || { xm_error 'Xray 版本格式无效。'; return 1; }
    version=${BASH_REMATCH[1]}
    if ! "${XM_PYTHON:-python3}" - "$version" <<'PYVERSION'
import re,sys
m=re.fullmatch(r"v?(\d+)\.(\d+)\.(\d+)",sys.argv[1])
sys.exit(0 if m and tuple(map(int,m.groups())) >= (26,10,29) else 1)
PYVERSION
    then
        xm_error 'Xray HY2 需要 v26.10.29 或更新版本，请先选择“版本升级”。'
        return 1
    fi
}
xm_add() {
    (($# >= 5)) || { xm_usage_error 'add 的参数不足。'; return 2; }
    case $1 in anytls|tuicv5) xm_usage_error '已移除 AnyTLS / TUIC v5 添加功能。'; return 2 ;; esac
    xm_ready && xm_work_begin || return 1
    local node type=$1 id=$2 name=$3 port=$4
    [[ $type != hysteria2 ]] || xm_hy2_core_ready || return 1
    case $type in
        vless-reality) (($# == 7 || $# == 11)) || { xm_usage_error 'VLESS 需要 SNI TARGET，可选的 UUID/私钥/公钥/ShortID 须同时提供。'; return 2; } ;;
        vless-xhttp|vless-xhttp-tls) ;; # protocol_new checks XHTTP variants after parsing --enc.
        vless-ws) (($# == 9 || $# == 10)) || { xm_usage_error 'WS需要SNI PATH CERT KEY，可选UUID。'; return 2; } ;;
        socks5) (($# == 5 || $# == 7)) || { xm_usage_error 'SOCKS5可选用户名和密码须成对。'; return 2; } ;;
        hysteria2) (($# == 8 || $# == 9)) || { xm_usage_error 'TLS协议需要SNI CERT KEY，可选密码。'; return 2; } ;;
        shadowsocks) (($# >= 5 && $# <= 7)) || { xm_usage_error 'SS2022 接受可选密码和加密算法（AES-128/AES-256完整名称）。'; return 2; } ;;
        *) xm_usage_error '不支持此协议。'; return 2 ;;
    esac
    node=$(protocol_new "$@") || return 1
    xm_node_unique_secrets "$node" || return 1
    jq -e --arg id "$id" --arg name "$name" --argjson port "$port" '.nodes | all(.id != $id and .name != $name and .port != $port)' "$XM_STATE" >/dev/null || { xm_error '节点 ID、名称或端口已经存在。'; return 1; }
    platform_port_available "$port" || { xm_error '该端口已被监听，请换一个端口。'; return 1; }
    jq --slurpfile state "$XM_STATE" '. as $node | $state[0] | .nodes += [$node]' <<< "$node" > "$XM_WORK_DIR/state.json" || return 1
    state_apply "$XM_WORK_DIR/state.json" || return 1
    xm_success "节点 $id 已保存。运行 share $id 查看客户端链接。"
}
xm_node_patch() {
    local node=$1 field=$2 value=$3 type candidate
    type=$(jq -r .type <<< "$node") || return 1
    [[ $field != shortid ]] || field=short_id
    case "$type:$field" in
        *:name|*:port|*:address|shadowsocks:password|vless-reality:uuid|vless-reality:sni|vless-reality:target|vless-reality:short_id|vless-reality:keys|vless-xhttp:uuid|vless-xhttp:sni|vless-xhttp:target|vless-xhttp:short_id|vless-xhttp:keys|vless-xhttp:enc|vless-xhttp:xhttp_options|vless-xhttp:tls|vless-xhttp:path|vless-xhttp:mode|vless-ws:uuid|vless-ws:sni|vless-ws:path|vless-ws:tls|anytls:sni|anytls:password|anytls:tls|hysteria2:sni|hysteria2:password|hysteria2:tls|tuicv5:sni|tuicv5:uuid|tuicv5:password|tuicv5:tls|socks5:username|socks5:password) ;;
        *) xm_error '该字段不属于当前节点协议；ID、类型和加密算法固定。'; return 2 ;;
    esac
    if [[ $field == enc ]]; then
        (($# == 3)) || return 2
        protocol_set_enc "$node" "$value"
        return
    elif [[ $field == xhttp_options ]]; then
        (($# == 3)) || return 2
        value=$(protocol_xhttp_options "$value") || return 1
        candidate=$(jq -c --argjson options "$value" 'if $options=={} then del(.xhttp_options) else .xhttp_options=$options end' <<< "$node") || return 1
    elif [[ $field == tls ]]; then
        (($# == 4 || $# == 5)) || { xm_error 'TLS需要证书和私钥路径，可选新SNI。'; return 2; }
        local tls sni=${5:-$(jq -r .sni <<< "$node")}
        tls=$(protocol_tls_read "$value" "$4" "$sni") || return 1
        candidate=$(printf '%s\0' "$node" "$tls" "$sni" | jq -Rsc 'split("\u0000") as $data | ($data[0]|fromjson) + ($data[1]|fromjson) | .sni=$data[2]') || return 1
        if [[ $type == vless-xhttp ]]; then
            candidate=$(jq -c 'del(.private_key,.public_key,.short_id,.target) | .security="tls"' <<< "$candidate") || return 1
        fi
    elif [[ $field == keys ]]; then
        (($# == 4)) || { xm_error 'REALITY 密钥须同时提供私钥和公钥。'; return 2; }
        candidate=$(printf '%s\0' "$node" "$value" "$4" | jq -Rsc 'split("\u0000") as $data | ($data[0]|fromjson) | .private_key=$data[1] | .public_key=$data[2]') || return 1
    elif [[ $field == port ]]; then
        (($# == 3)) && [[ $value =~ ^[1-9][0-9]{0,4}$ ]] || { xm_error '端口须为 1..65535，不接受前导零。'; return 2; }
        candidate=$(jq -c --argjson port "$value" '.port=$port' <<< "$node") || return 1
    else
        (($# == 3)) || return 2
        candidate=$(printf '%s\0' "$node" "$value" | jq -Rsc --arg field "$field" 'split("\u0000") as $data | ($data[0]|fromjson) | .[$field]=$data[1]') || return 1
    fi
    protocol_validate_node "$candidate" || return 1
    printf '%s\n' "$candidate"
}
xm_edit_conflicts() {
    local original=$1 candidate=$2 id port previous_port name
    id=$(jq -r .id <<< "$original"); port=$(jq -r .port <<< "$candidate")
    previous_port=$(jq -r .port <<< "$original"); name=$(jq -r .name <<< "$candidate")
    jq -e --arg id "$id" --arg name "$name" --argjson port "$port" '.nodes|all(.id==$id or (.name!=$name and .port!=$port))' "$XM_STATE" >/dev/null || { xm_error '名称或端口与其他节点冲突，请重新输入。'; return 1; }
    xm_node_unique_secrets "$candidate" "$id" || return 1
    [[ $port == "$previous_port" ]] || platform_port_available "$port" || { xm_error '新端口已被监听，请重新输入。'; return 1; }
}
xm_edit() {
    (($# >= 3 && $# <= 5)) || { xm_usage_error 'edit ID FIELD VALUE；keys需PRIVATE PUBLIC，tls需CERT KEY [SNI]。'; return 2; }
    local id=$1 original candidate actual
    shift
    xm_ready || return 1
    original=$(jq -ec --arg id "$id" '.nodes[]|select(.id==$id)' "$XM_STATE") || { xm_error '节点不存在。'; return 1; }
    xm_selected_unchanged "$id" || return 1
    candidate=$(xm_node_patch "$original" "$@") || return $?
    [[ -z ${XM_EXPECTED_CANDIDATE:-} || $candidate == "$XM_EXPECTED_CANDIDATE" ]] || { xm_error '输入的证书文件已变化，请重新编辑。'; return 1; }
    xm_edit_conflicts "$original" "$candidate" || return 1
    xm_unlock
    [[ $candidate != "$original" ]] || { xm_info '节点未变化，无须保存。'; return 0; }
    xm_node_summary "$candidate"
    xm_confirm "保存节点 $id 的修改？" || return 2
    # Human input holds no lock. Verify the exact source again when committing.
    xm_ready || return 1
    actual=$(jq -ec --arg id "$id" '.nodes[]|select(.id==$id)' "$XM_STATE") || return 1
    [[ $actual == "$original" ]] || { xm_error '节点信息已变化，请重新选择并编辑。'; return 1; }
    xm_selected_unchanged "$id" && protocol_validate_node "$candidate" && xm_edit_conflicts "$original" "$candidate" && xm_work_begin || return 1
    jq --arg id "$id" --slurpfile state "$XM_STATE" '. as $node | $state[0] | .nodes|=map(if .id==$id then $node else . end)' <<< "$candidate" > "$XM_WORK_DIR/state.json" || return 1
    state_apply "$XM_WORK_DIR/state.json" "" maintenance || return 1
    xm_success "节点 $id 已更新，ID 与类型保持不变。"
}
xm_edit_secret() {
    local variable=$1 prompt=$2 default=$3 reply
    [[ $variable =~ ^[A-Z_][A-Z0-9_]*$ ]] || return 1
    while :; do
        xm_ui_prompt "$prompt" '回车保持现有值；输入隐藏；:q 取消'
        local status=0
        IFS= read -r -s reply || status=$?
        xm_ui_input_end
        [[ $status == 0 ]] || return 2
        [[ $reply != :q ]] || return 2
        xm_input_safe "$reply" || { xm_error '输入不能含控制字符。'; continue; }
        [[ -n $reply ]] || reply=$default
        printf -v "$variable" '%s' "$reply"
        return 0
    done
}
# URI credentials remain in shell memory/stdin, never in a child argv. Read at
# most one bounded line, hide TTY input, and accept a final line without LF.
xm_route_read_uri() {
    local reply='' result=0
    [[ ! -t 0 ]] || xm_ui_prompt '落地节点链接（ss:// / vless:// 等）' '输入隐藏；:q 取消'
    IFS= read -r -s -n 8193 reply || result=$?
    [[ ! -t 0 ]] || xm_ui_input_end
    [[ $reply != :q ]] || { xm_info '已取消。'; return 2; }
    [[ $result == 0 || -n $reply ]] || { xm_error '未读取到上游节点链接，已取消。'; return 2; }
    [[ -n $reply && ${#reply} -le 8192 ]] && xm_input_safe "$reply" || { xm_error '上游链接须为单行，最多 8192 字符，不能含控制字符。'; return 2; }
    XM_ROUTE_URI=$reply
}
xm_route_summary() {
    local node=$1 route summary
    if ! jq -e 'has("outbound_route")' <<< "$node" >/dev/null; then
        jq '{id,enabled:false,mode:"direct"}' <<< "$node"; return $?
    fi
    route=$(jq -c .outbound_route <<< "$node") || return 1
    summary=$(printf '%s' "$route" | protocol_outbound_summary) || return 1
    printf '%s\0' "$node" "$summary" | jq -Rsc 'split("\u0000") as $v | ($v[0]|fromjson) as $n | ($v[1]|fromjson) + {id:$n.id,enabled:true,mode:$n.outbound_route.mode,domain_count:($n.outbound_route.domains|length),ip_count:($n.outbound_route.ips|length)}'
}
xm_route_display() {
    local summary mode endpoint
    summary=$(xm_route_summary "$1") || return 1
    if [[ $(jq -r .enabled <<< "$summary") == false ]]; then
        printf '%s' '[["出站","直连（未设置落地节点）"]]' | xm_ui_fields
        return $?
    fi
    if [[ $(jq -r .mode <<< "$summary") == all ]]; then mode='全部流量经落地节点'
    else mode="指定域名/IP 经上游；未匹配直连（域名 $(jq -r .domain_count <<< "$summary") / IP $(jq -r .ip_count <<< "$summary")）"; fi
    endpoint=$(jq -r 'if (.address|contains(":")) then "["+.address+"]:"+(.port|tostring) else .address+":"+(.port|tostring) end' <<< "$summary") || return 1
    jq -n --arg mode "$mode" --arg endpoint "$endpoint" --arg protocol "$(jq -r .protocol <<< "$summary")" '[["出站",$mode],["落地",$protocol+" · "+$endpoint]]' | xm_ui_fields
    xm_info '链路：客户端 → 当前节点 → 落地节点 → 目标网站。'
}
xm_route_commit() {
    local original=$1 candidate=$2 prompt=$3 id actual
    id=$(jq -r .id <<< "$original") || return 1
    [[ $candidate != "$original" ]] || { xm_info '出站路由未变化，无须保存。'; return 0; }
    xm_ui_heading '确认出站路由'
    xm_node_summary "$original"
    protocol_validate_node "$candidate" && xm_route_display "$candidate" || return 1
    xm_confirm "$prompt" || return 2
    xm_ready || return 1
    actual=$(jq -ec --arg id "$id" '.nodes[]|select(.id==$id)' "$XM_STATE") || { xm_error '节点已删除，请重新选择。'; return 1; }
    [[ $actual == "$original" ]] || { xm_error '节点信息已变化，请重新选择并设置出站路由。'; return 1; }
    xm_selected_unchanged "$id" && protocol_validate_node "$candidate" && xm_work_begin || return 1
    jq --arg id "$id" --slurpfile state "$XM_STATE" '. as $node | $state[0] | .nodes|=map(if .id==$id then $node else . end)' <<< "$candidate" > "$XM_WORK_DIR/state.json" || return 1
    state_apply "$XM_WORK_DIR/state.json" '' maintenance || return 1
    xm_success "节点 $id 的出站路由已保存。"
}
xm_route() {
    local action=${1:-} id original candidate route mode domains ips XM_ROUTE_URI prompt
    (($# >= 2)) || { xm_usage_error 'route add|delete|show ID；add 从标准输入读取链接。'; return 2; }
    shift; id=$1; shift
    case $action in
        add) (($# <= 3)) || { xm_usage_error 'route add ID [all|rules [DOMAINS_JSON IPS_JSON]]；链接须从标准输入读取。'; return 2; }; mode=${1:-all}; domains=${2:-[]}; ips=${3:-[]} ;;
        delete|show) (($# == 0)) || { xm_usage_error 'route delete/show 只接受节点 ID。'; return 2; } ;;
        *) xm_usage_error 'route 仅支持 add、delete、show。'; return 2 ;;
    esac
    xm_ready || return 1
    original=$(jq -ec --arg id "$id" '.nodes[]|select(.id==$id)' "$XM_STATE") || { xm_error '节点不存在。'; return 1; }
    xm_selected_unchanged "$id" || return 1
    xm_unlock
    case $action in
        show) xm_route_summary "$original"; return $? ;;
        delete)
            jq -e 'has("outbound_route")' <<< "$original" >/dev/null || { xm_info '此节点没有出站路由，无须删除。'; return 0; }
            candidate=$(jq -c 'del(.outbound_route)' <<< "$original") || return 1
            prompt="删除节点 $id 的出站路由并恢复直连？" ;;
        add)
            [[ $(protocol_engine "$(jq -r .type <<< "$original")" "$(jq -r '.engine // empty' <<< "$original")") == xray ]] || { xm_error '此历史辅助核心节点不支持 Xray 出站路由。'; return 2; }
            xm_route_read_uri || return $?
            route=$(protocol_outbound_route "$XM_ROUTE_URI" "$mode" "$domains" "$ips") || return 1
            unset XM_ROUTE_URI
            candidate=$(printf '%s\0' "$original" "$route" | jq -Rsc 'split("\u0000") as $v | ($v[0]|fromjson) + {outbound_route:($v[1]|fromjson)}') || return 1
            if jq -e 'has("outbound_route")' <<< "$original" >/dev/null; then prompt="替换节点 $id 已有的出站路由？"
            else prompt="为节点 $id 添加出站路由？"; fi ;;
    esac
    xm_route_commit "$original" "$candidate" "$prompt"
}
xm_menu_route_add() {
    local node=$1 id XM_CHOICE XM_DOMAINS='[]' XM_IPS='[]' mode
    id=$(jq -r .id <<< "$node") || return 1
    xm_ui_heading '设置落地节点'
    xm_node_summary "$node"
    xm_info '客户端 → 当前节点 → 落地节点 → 目标网站。'
    xm_info '粘贴另一台服务器的 ss:// 或 vless:// 单节点链接。'
    xm_ui_item 1 '全部流量经落地节点'; xm_ui_item 2 '指定域名/IP 分流'; xm_ui_item 0 '返回'
    while :; do
        xm_read XM_CHOICE '路由模式编号' '1' || return 2
        case $XM_CHOICE in 0) return 0 ;; 1) mode=all; break ;; 2) mode=rules; break ;; *) xm_error '请输入 1、2 或 0。' ;; esac
    done
    if [[ $mode == rules ]]; then
        xm_info '域名和 IP 使用 JSON 数组；至少一项非空，两类规则独立匹配，未匹配直连。'
        xm_read XM_DOMAINS '域名规则数组，例如 ["domain:example.com"]' '[]' || return 2
        xm_read XM_IPS 'IP/CIDR 规则数组，例如 ["203.0.113.0/24"]' '[]' || return 2
    fi
    xm_info '接下来粘贴落地节点链接；输入隐藏，保存前显示脱敏摘要并确认。'
    xm_dispatch route add "$id" "$mode" "$XM_DOMAINS" "$XM_IPS"
}
xm_menu_edit() {
    local original=$1 field=${2:-} type id XM_ENC_MODE XM_CHOICE XM_VALUE XM_PRIVATE XM_PUBLIC XM_CERT XM_KEY XM_SNI XM_CONFIRM candidate index
    local -a fields=(port address) captions=('监听端口' '对外地址（IP/域名）')
    type=$(jq -r .type <<< "$original"); id=$(jq -r .id <<< "$original")
    if [[ -z $field ]]; then
        case $type in
            vless-reality|vless-xhttp)
                if [[ $(jq -r '.security // "reality"' <<< "$original") == tls ]]; then
                    fields+=(sni uuid); captions+=('TLS SNI' 'UUID')
                else
                    fields+=(sni target uuid short_id keys)
                    captions+=('REALITY SNI' 'REALITY 目标（域名:端口）' 'UUID' 'ShortID（偶数位十六进制）' 'REALITY 公私钥（成对替换）')
                fi
                if [[ $type == vless-xhttp ]]; then
                    fields+=(path mode xhttp_options enc tls)
                    captions+=('XHTTP 路径' 'XHTTP 模式（auto/packet-up/stream-up/stream-one）' 'XHTTP 自定义传输参数' 'VLESS Encryption（ENC）' '使用 TLS 证书和私钥（替换当前传输安全设置）')
                fi ;;
            shadowsocks)
                fields+=(password)
                if [[ $(jq -r .method <<< "$original") == 2022-blake3-aes-256-gcm ]]; then captions+=('SS2022 AES-256 主密钥（32字节Base64）')
                else captions+=('SS2022 AES-128 主密钥（16字节Base64）'); fi ;;
            socks5) fields+=(username password); captions+=('认证用户名（3..64字母数字_-）' '认证密码（16..128字符）') ;;
            vless-ws|anytls|hysteria2|tuicv5)
                fields+=(sni tls); captions+=('TLS SNI（须匹配证书SAN）' 'TLS证书/私钥（成对替换，可同时修改SNI）')
                if [[ $type == vless-ws ]]; then fields+=(uuid path); captions+=('UUID' 'WS路径（/开头，字母数字/_-）')
                else fields+=(password); captions+=('认证密码（16..256字符）'); fi
                if [[ $type == tuicv5 ]]; then fields+=(uuid); captions+=('UUID'); fi ;;

            *) return 1 ;;
        esac
        xm_ui_heading '修改节点配置'
        for ((index=0; index<${#fields[@]}; index++)); do xm_ui_item "$((index+1))" "${captions[index]}"; done
        xm_ui_item 0 '返回'
        while :; do
            xm_read XM_CHOICE '配置编号' '0' || return 2
            [[ $XM_CHOICE != 0 ]] || return 0
            if [[ $XM_CHOICE =~ ^[1-9][0-9]{0,2}$ ]] && ((XM_CHOICE <= ${#fields[@]})); then index=$((XM_CHOICE-1)); field=${fields[index]}; break; fi
            xm_error '请输入列表中的配置编号或 0。'
        done
    else
        index=0
        case $field in
            name) captions=('显示名称') ;;
            port) captions=('监听端口') ;;
            address) captions=('对外地址（IP/域名）') ;;
            sni) captions=('SNI（TLS类型须匹配证书SAN）') ;;
            *) xm_error '未知快捷字段。'; return 2 ;;
        esac
    fi
    xm_info '回车保留当前值；:q 取消。ID 与协议类型固定，秘密不默认回显。'
    while :; do
        case $field in
            enc)
                xm_menu_enc_mode keep || return 2
                [[ $XM_ENC_MODE != keep ]] || return 0
                candidate=$(xm_menu_enc_candidate "$original" "$XM_ENC_MODE") || return $?
                XM_VALUE=$XM_ENC_MODE ;;
            xhttp_options)
                XM_VALUE=$(xm_menu_xhttp_options "$(jq -c '.xhttp_options // {}' <<< "$original")") || return 2
                candidate=$(xm_node_patch "$original" "$field" "$XM_VALUE") || continue ;;
            tls)
                xm_read XM_SNI '新TLS SNI' "$(jq -r .sni <<< "$original")" || return 2
                xm_read XM_CERT '新证书绝对路径' '/etc/ssl/xray/fullchain.pem' || return 2
                xm_read XM_KEY '匹配私钥绝对路径' '/etc/ssl/xray/private.key' || return 2
                candidate=$(xm_node_patch "$original" tls "$XM_CERT" "$XM_KEY" "$XM_SNI") || continue ;;
            keys)
                xm_edit_secret XM_PRIVATE 'REALITY 私钥（回车保持现有值）' "$(jq -r .private_key <<< "$original")" || return 2
                xm_edit_secret XM_PUBLIC 'REALITY 公钥（回车保持现有值）' "$(jq -r .public_key <<< "$original")" || return 2
                candidate=$(xm_node_patch "$original" keys "$XM_PRIVATE" "$XM_PUBLIC") || continue ;;
            uuid|short_id|password)
                xm_edit_secret XM_VALUE "${captions[index]}（回车保持现有值）" "$(jq -r --arg field "$field" '.[$field]' <<< "$original")" || return 2
                candidate=$(xm_node_patch "$original" "$field" "$XM_VALUE") || continue ;;
            *)
                xm_read XM_VALUE "${captions[index]}" "$(jq -r --arg field "$field" '.[$field]' <<< "$original")" || return 2
                candidate=$(xm_node_patch "$original" "$field" "$XM_VALUE") || continue ;;
        esac
        xm_edit_conflicts "$original" "$candidate" || continue
        break
    done
    [[ $candidate != "$original" ]] || { xm_info '节点未变化，无须保存。'; return 0; }
    xm_node_summary "$candidate"
    xm_read XM_CONFIRM '保存修改？输入 y/yes（不区分大小写）' 'no' || return 2
    xm_yes "$XM_CONFIRM" || { xm_info '已取消修改。'; return 2; }
    local XM_YES=1 XM_EXPECTED_CANDIDATE=$candidate
    if [[ $field == tls ]]; then xm_dispatch edit "$id" tls "$XM_CERT" "$XM_KEY" "$XM_SNI"
    elif [[ $field == enc && $XM_VALUE != none ]]; then
        xm_dispatch edit "$id" enc manual < <(jq -r '.decryption,.encryption' <<< "$candidate")
    elif [[ $field == keys ]]; then xm_dispatch edit "$id" keys "$XM_PRIVATE" "$XM_PUBLIC"; else xm_dispatch edit "$id" "$field" "$XM_VALUE"; fi
}
xm_menu_node_details() {
    local node=$1 XM_CHOICE
    jq '[["核心",(if .type=="hysteria2" then (if .engine=="xray" then "Xray" else "sing-box（历史节点）" end) elif .type=="anytls" or .type=="tuicv5" then "sing-box（历史节点）" else "Xray" end)]] + [to_entries[] | select(.key=="sni" or .key=="target" or .key=="path" or .key=="mode" or .key=="method") | [(if .key=="sni" then "SNI" elif .key=="target" then "目标" elif .key=="path" then "路径" elif .key=="mode" then "模式" else "加密" end),.value]]' <<< "$node" | xm_ui_fields || return 1
    if [[ $(jq -r .type <<< "$node") == vless-xhttp ]]; then
        jq '[[ "传输安全",(.security // "reality")],["ENC",(if has("encryption") then "开启（X25519）" else "关闭" end)],["传输参数",((.xhttp_options // {})|tojson)]]' <<< "$node" | xm_ui_fields || return 1
    fi
    xm_info '凭据保持隐藏；查看客户端链接请选择“分享链接”。'
    xm_route_display "$node" || return 1
    printf '\n' >&2
    xm_ui_item 1 '修改名称'; xm_ui_item 2 '修改端口'; xm_ui_item 3 '修改 IP/地址'
    local has_sni=0
    if jq -e 'has("sni")' <<< "$node" >/dev/null; then has_sni=1; xm_ui_item 4 '修改 SNI'; fi
    xm_ui_item 5 '更多配置'
    local has_route_support=1
    [[ $(protocol_engine "$(jq -r .type <<< "$node")" "$(jq -r '.engine // empty' <<< "$node")") == xray ]] || has_route_support=0
    if [[ $has_route_support == 1 ]]; then xm_ui_item 6 '设置出站 / 落地节点'; xm_ui_item 7 '删除出站 / 恢复直连'; fi
    xm_ui_item 0 '返回'
    while :; do
        xm_read XM_CHOICE '节点操作编号' '0' || return 2
        case $XM_CHOICE in
            0) return 0 ;;
            1) xm_menu_edit "$node" name; return $? ;;
            2) xm_menu_edit "$node" port; return $? ;;
            3) xm_menu_edit "$node" address; return $? ;;
            4) if [[ $has_sni == 1 ]]; then xm_menu_edit "$node" sni; return $?; fi; xm_error '此协议没有 SNI，请选择已显示的编号。' ;;
            5) xm_menu_edit "$node"; return $? ;;
            6) if [[ $has_route_support == 1 ]]; then xm_menu_route_add "$node"; return $?; fi; xm_error '此辅助核心节点暂不支持 Xray 出站路由。' ;;
            7) if [[ $has_route_support == 1 ]]; then xm_dispatch route delete "$(jq -r .id <<< "$node")"; return $?; fi; xm_error '此辅助核心节点暂不支持 Xray 出站路由。' ;;
            *) xm_error '请输入已显示的节点操作编号或 0。' ;;
        esac
    done
}

xm_delete() {
    (($# == 1)) || { xm_usage_error 'delete 需要节点 ID。'; return 2; }
    xm_ready && xm_work_begin || return 1
    jq -e --arg id "$1" '.nodes | any(.id == $id)' "$XM_STATE" >/dev/null || { xm_error '节点不存在。'; return 1; }
    xm_selected_unchanged "$1" || return 1
    xm_confirm "删除节点 $1？" || return 2
    xm_selected_unchanged "$1" || return 1
    jq --arg id "$1" '.nodes |= map(select(.id != $id))' "$XM_STATE" > "$XM_WORK_DIR/state.json" || return 1
    state_apply "$XM_WORK_DIR/state.json" "" maintenance || return 1
    xm_success "节点 $1 已删除。"
}
xm_share() {
    (($# == 1)) || { xm_usage_error 'share 需要节点 ID。'; return 2; }
    xm_ready || return 1
    local node
    node=$(jq -ec --arg id "$1" '.nodes[] | select(.id == $id)' "$XM_STATE") || { xm_error '节点不存在。'; return 1; }
    xm_selected_unchanged "$1" || return 1
    protocol_share "$node"
}
xm_services_restore_running() {
    local main_running=$1 extra_running=$2 failed=0
    xm_service_call stop >/dev/null 2>&1 || failed=1
    if [[ -x $XM_EXTRA_BIN ]]; then xm_extra_service_call stop >/dev/null 2>&1 || failed=1; fi
    if [[ $main_running == 1 ]]; then xm_service_call start >/dev/null 2>&1 && platform_health >/dev/null 2>&1 || failed=1; fi
    if [[ $extra_running == 1 ]]; then xm_extra_service_call start >/dev/null 2>&1 && platform_extra_health >/dev/null 2>&1 || failed=1; fi
    return "$failed"
}
xm_services_restore_enabled() {
    local main_enabled=$1 extra_enabled=$2 include_extra=$3 failed=0
    if [[ $main_enabled == 1 ]]; then xm_service_call enable || failed=1; else xm_service_call disable || failed=1; fi
    if [[ $include_extra == 1 ]]; then
        if [[ $extra_enabled == 1 ]]; then xm_extra_service_call enable || failed=1; else xm_extra_service_call disable || failed=1; fi
    fi
    return "$failed"
}
xm_service_validate() {
    xm_work_begin && xm_private_temp || return 1
    protocol_generate "$XM_STATE" "$XM_TEMP_DIR/check.json" && state_native_validate "$XM_BIN" "$XM_TEMP_DIR/check.json" || return 1
    cmp -s "$XM_TEMP_DIR/check.json" "$XM_CONFIG" || { xm_error 'Xray 配置与状态不一致，请导入配置恢复。'; return 1; }
    if protocol_has_extra "$XM_STATE"; then
        platform_extra_ensure && protocol_generate_extra "$XM_STATE" "$XM_TEMP_DIR/check-extra.json" && state_extra_native_validate "$XM_TEMP_DIR/check-extra.json" || return 1
        cmp -s "$XM_TEMP_DIR/check-extra.json" "$XM_EXTRA_CONFIG" || { xm_error '辅助核心配置与状态不一致，请导入配置恢复。'; return 1; }
    fi
    xm_temp_cleanup
}
xm_service() {
    (($# == 1)) || { xm_usage_error 'service 需要一个操作。'; return 2; }
    case $1 in start|stop|restart|status|enable|disable) ;; *) xm_usage_error '未知服务操作。'; return 2 ;; esac
    xm_ready || return 1
    local main_running=0 extra_running=0 failed=0 action=$1
    local main_enabled=0 extra_enabled=0 include_extra=0 enabled_status=0
    main_running=$(xm_service_running main) || return 1
    if [[ -x $XM_EXTRA_BIN ]]; then extra_running=$(xm_service_running extra) || return 1; fi
    if [[ $action == status ]]; then
        xm_info "Xray：$([[ $main_running == 1 ]] && printf 运行中 || printf 已停止)"
        xm_info "辅助核心：$([[ $extra_running == 1 ]] && printf 运行中 || printf 已停止或未安装)"
        return 0
    fi
    if [[ $action == start || $action == restart ]]; then xm_service_validate || return 1; fi
    if [[ $action == enable || $action == disable ]]; then
        if platform_service_enabled main; then main_enabled=1; else
            enabled_status=$?
            [[ $enabled_status == 1 ]] || { xm_error '无法确认 Xray 开机状态，未改变服务。'; return 1; }
        fi
        if [[ -x $XM_EXTRA_BIN ]] && { [[ $action == disable ]] || protocol_has_extra "$XM_STATE"; }; then
            include_extra=1
            if platform_service_enabled extra; then extra_enabled=1; else
                enabled_status=$?
                [[ $enabled_status == 1 ]] || { xm_error '无法确认辅助核心开机状态，未改变服务。'; return 1; }
            fi
        fi
    fi
    xm_service_call "$action" || failed=1
    if [[ $failed == 0 && ( $action == start || $action == restart ) ]]; then platform_health || failed=1; fi
    if [[ $failed == 0 && -x $XM_EXTRA_BIN ]]; then
        if [[ $action == stop || $action == disable ]] || protocol_has_extra "$XM_STATE"; then
            xm_extra_service_call "$action" || failed=1
            if [[ $failed == 0 && ( $action == start || $action == restart ) ]]; then platform_extra_health || failed=1; fi
        fi
    fi
    if [[ $failed == 1 ]]; then
        if [[ $action == start || $action == restart || $action == stop ]]; then xm_services_restore_running "$main_running" "$extra_running" || xm_error '服务运行状态恢复失败，请诊断。'; fi
        if [[ $action == enable || $action == disable ]]; then
            if xm_services_restore_enabled "$main_enabled" "$extra_enabled" "$include_extra"; then
                xm_warning '已恢复各核心原来的开机启动状态。'
            else
                xm_error '开机启动状态恢复未完成，请分别检查 Xray 和辅助核心。'
            fi
        fi
        xm_error '服务操作失败。'; return 1
    fi
    xm_success "服务操作完成：${action}（Xray 和已配置的辅助核心）。"
}
xm_logs() {
    (($# <= 2)) || { xm_usage_error 'logs 接受日志来源和行数。'; return 2; }
    local lines=80 source=main
    if (($# > 0)); then
        case $1 in
            main|extra|update|restart) source=$1; lines=${2:-80} ;;
            *) (($# == 1)) || { xm_usage_error '格式：logs [main|extra|update|restart] [行数]。'; return 2; }; lines=$1 ;;
        esac
    fi
    [[ $lines =~ ^[0-9]+$ && ${#lines} -le 4 ]] && ((10#$lines >= 1 && 10#$lines <= 1000)) || { xm_usage_error '行数必须在 1..1000。'; return 2; }
    # Logs remain accessible when the node state is damaged or a first install
    # failed; reading them must not depend on successful protocol validation.
    xm_require_root && platform_detect || return 1
    xm_owned "$XM_LOG" && xm_path_no_links "$XM_LOG" || { xm_error '日志目录不属于本项目。'; return 1; }
    platform_logs "$lines" "$source"
}
xm_diagnose() {
    (($# == 0)) || { xm_usage_error 'diagnose 不接受参数。'; return 2; }
    xm_require_root && xm_need_commands jq flock && platform_detect && xm_installed && xm_lock && xm_work_begin && xm_private_temp || return 1
    local failed=0 state_ok=0 has_extra=0 core_info
    printf '系统：%s %s | 架构：%s | init：%s\n' "$XM_OS" "$XM_OS_VERSION" "$XM_ARCH" "$XM_INIT"
    if core_info=$("$XM_BIN" version); then printf '%s\n' "${core_info%%$'\n'*}"; else xm_error '无法读取 Xray 核心版本。'; failed=1; fi
    if state_validate "$XM_STATE" maintenance; then
        state_ok=1
        printf '状态核心：%s | 节点：%s\n' "$(jq -r .core_version "$XM_STATE")" "$(jq '.nodes|length' "$XM_STATE")"
        protocol_has_extra "$XM_STATE" && has_extra=1
    else
        xm_error '节点状态校验失败；继续检查各核心服务，跳过配置生成。'; failed=1
        [[ ! -x $XM_EXTRA_BIN ]] || has_extra=1
    fi
    if [[ $state_ok == 1 ]]; then
        if protocol_generate "$XM_STATE" "$XM_TEMP_DIR/check.json" && state_native_validate "$XM_BIN" "$XM_TEMP_DIR/check.json" && cmp -s "$XM_TEMP_DIR/check.json" "$XM_CONFIG"; then
            xm_ok 'Xray 状态与原生配置校验通过。'
        else xm_error 'Xray 配置校验失败或与活跃配置不一致。'; failed=1; fi
    fi
    if xm_service_call status >/dev/null 2>&1; then
        if platform_health; then xm_ok 'Xray 服务健康。'; else xm_error 'Xray 服务运行中，但健康检查失败。'; failed=1; fi
    else xm_info 'Xray 服务已停止（请确认是否为手动停止）。'; failed=1; fi
    if [[ $has_extra == 1 ]]; then
        if [[ $state_ok == 1 ]]; then
            if protocol_generate_extra "$XM_STATE" "$XM_TEMP_DIR/check-extra.json" && state_extra_native_validate "$XM_TEMP_DIR/check-extra.json" && cmp -s "$XM_TEMP_DIR/check-extra.json" "$XM_EXTRA_CONFIG"; then
                xm_ok '辅助核心状态与原生配置校验通过。'
            else xm_error '辅助核心配置校验失败或与活跃配置不一致。'; failed=1; fi
        fi
        if xm_extra_service_call status >/dev/null 2>&1; then
            if platform_extra_health; then xm_ok '辅助核心服务健康。'; else xm_error '辅助核心服务运行中，但健康检查失败。'; failed=1; fi
        else xm_info '辅助核心服务已停止（请确认是否为手动停止）。'; failed=1; fi
    fi
    xm_temp_cleanup
    return "$failed"
}
xm_backup() {
    (($# == 1)) || { xm_usage_error 'export 需要绝对文件路径。'; return 2; }
    [[ $1 == /* && $1 != */ ]] || { xm_usage_error '导出路径必须是绝对文件路径。'; return 2; }
    xm_ready && xm_path_no_links "$1" || return 1
    xm_export_snapshot "$XM_STATE" "$1" || { xm_error '导出写入失败：目录须存在，目标必须是尚不存在的普通文件。'; return 1; }
    xm_success "配置已导出：${1}；节点 $(jq '.nodes|length' "$XM_STATE")；权限 0600。"
    xm_warning '文件包含密码、私钥和证书，迁移完成后请妥善保管。'
}
xm_restore() {
    (($# == 1)) || { xm_usage_error 'import 需要现有配置的绝对路径。'; return 2; }
    [[ $1 == /* && $1 != */ ]] && xm_path_no_links "$1" || { xm_usage_error '导入须选择安全的绝对文件路径。'; return 2; }
    xm_ready && xm_work_begin || return 1
    local before node port already_owned count
    before=$(jq -c . "$XM_STATE") || return 1
    xm_import_snapshot "$1" "$XM_WORK_DIR/import.json" || return 1
    state_validate "$XM_WORK_DIR/import.json" || return 1
    count=$(jq '.nodes|length' "$XM_WORK_DIR/import.json") || return 1
    xm_info "导入文件：${1}；节点数：${count}；替换全部当前节点，核心版本保持。"
    xm_unlock
    xm_confirm '确认导入配置并替换当前节点？' || return 2
    xm_ready || return 1
    [[ $(jq -c . "$XM_STATE") == "$before" ]] || { xm_error '当前节点已被其他操作修改，请重新选择导入文件。'; return 1; }
    while IFS= read -r node; do
        port=$(jq -r .port <<< "$node")
        already_owned=$(jq -r --argjson port "$port" '.nodes|any(.port==$port)' "$XM_STATE")
        if [[ $already_owned != true ]]; then platform_port_available "$port" || { xm_error "导入端口冲突：$port"; return 1; }; fi
    done < <(jq -c '.nodes[]' "$XM_WORK_DIR/import.json")
    jq --arg version "$(jq -r .core_version "$XM_STATE")" '.core_version=$version' "$XM_WORK_DIR/import.json" > "$XM_WORK_DIR/state.json" || return 1
    state_apply "$XM_WORK_DIR/state.json" || return 1
    xm_success "已导入 $count 个节点：${1}；各核心原运行状态已保留。"
}
xm_uninstall() {
    (($# == 0)) || { xm_usage_error 'uninstall 不接受参数。'; return 2; }
    xm_require_root && xm_need_commands jq flock && platform_detect || return 1
    # A failed first install may have no state/core. Only fully owned directory
    # roots can reach the unchanged allowlist/resource/account/ledger preflight.
    local directory
    for directory in "$XM_HOME" "$XM_ETC" "$XM_DATA" "$XM_LOG"; do
        xm_path_no_links "$directory" && xm_owned "$directory" || { xm_error '未发现安全的受管安装现场，拒绝卸载。'; return 1; }
    done
    xm_lock || return 1
    xm_warning '完全卸载将清除本项目目录、节点、日志、核心、服务、账户、xy 和已记录且不共享的新增依赖。外部导出与证书文件保留。'
    xm_confirm '确认完全卸载？' || return 2
    [[ $XM_TX_ACTIVE == 0 ]] || { xm_error '当前事务尚未完成，拒绝卸载并保留现场。'; return 1; }
    xm_temp_cleanup; xm_work_end
    platform_clean_uninstall_preflight || return 1
    if [[ -z $XM_ROOT ]]; then
        if [[ -e $(_platform_main_service_path) ]]; then xm_service_call stop && xm_service_call disable || return 1; fi
    elif [[ -x $XM_BIN && -f $XM_STATE ]]; then
        xm_service_call stop && xm_service_call disable || return 1
    fi
    if [[ -x $XM_EXTRA_BIN ]]; then xm_extra_service_call stop && xm_extra_service_call disable || return 1; fi
    if [[ -n $XM_LOCK_FD ]]; then
        platform_restart_schedule disable {XM_LOCK_FD}>&- || return 1
        platform_system_update_schedule disable {XM_LOCK_FD}>&- || return 1
    else
        platform_restart_schedule disable || return 1
        platform_system_update_schedule disable || return 1
    fi
    platform_clean_uninstall || return 1
    xm_success '完全卸载完成；用户外部导出和证书保留。'
}
# Fixed GitHub endpoints only. Bound response bytes even on older curl versions.
xm_manager_fetch() (
    set -o pipefail
    curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' --tlsv1.2 --connect-timeout 15 --max-time 90 --max-filesize 1048576 "$1" | head -c 1048577 > "$2" || return 1
    [[ $(wc -c < "$2") -le 1048576 ]]
)
xm_update_manager() (
    (($# == 0)) || { xm_usage_error 'update-manager 不接受参数。'; return 2; }
    [[ -z $XM_ROOT ]] || { xm_error '隔离模式不能执行宿主部署入口，请在真实安装环境更新管理脚本。'; return 1; }
    xm_ready && xm_need_commands curl sha256sum head sh || return 1
    local executing=0 preserve_backup=0
    local update_dir ref_sha runtime_sha file code_state core_digest before_state restore_failed=0
    local -a code_files=(xray-manager.sh install.sh deploy.sh lib/common.sh lib/state.sh lib/platform.sh lib/protocol.sh assets/xray-outbound.py assets/xray-manager.service assets/xray-manager.openrc assets/xray-manager.logrotate assets/xray-manager-restart.service assets/xray-manager-restart.timer assets/xray-manager-restart.openrc assets/xray-manager-restart.py assets/xray-manager-system-update.service assets/xray-manager-system-update.timer assets/xray-manager-system-update.openrc assets/xray-manager-system-update.py assets/xy assets/xray-manager-extra.service assets/xray-manager-extra.openrc)
    update_dir=$(mktemp -d) || return 1
    chmod 0700 "$update_dir" || { rm -rf -- "$update_dir"; return 1; }
    trap 'if [[ $preserve_backup == 0 ]]; then rm -rf -- "$update_dir"; fi; xm_unlock' EXIT
    trap 'if [[ $executing == 1 ]]; then preserve_backup=1; xm_error "更新执行被中断；管理代码备份保留于 $update_dir/code，请检查安装状态。"; fi; exit 130' INT
    trap 'if [[ $executing == 1 ]]; then preserve_backup=1; xm_error "更新执行被中断；管理代码备份保留于 $update_dir/code，请检查安装状态。"; fi; exit 143' TERM
    trap 'if [[ $executing == 1 ]]; then preserve_backup=1; xm_error "更新执行被中断；管理代码备份保留于 $update_dir/code，请检查安装状态。"; fi; exit 129' HUP
    before_state=$(sha256sum "$XM_STATE") || return 1
    core_digest=$(sha256sum "$XM_BIN") || return 1
    xm_unlock
    xm_info '正在查询项目 main 的最新管理脚本。'
    xm_manager_fetch 'https://api.github.com/repos/miaoshououdezhi/AI/git/ref/heads/main' "$update_dir/ref.json" || { xm_error '查询失败或响应超过 1 MiB，未修改安装。'; return 1; }
    ref_sha=$(jq -er 'select(.ref=="refs/heads/main" and .object.type=="commit") | .object.sha | select(type=="string" and test("^[0-9a-f]{40}$"))' "$update_dir/ref.json") || { xm_error 'GitHub main 引用格式无效，未修改安装。'; return 1; }
    xm_manager_fetch "https://raw.githubusercontent.com/miaoshououdezhi/AI/$ref_sha/deploy.sh" "$update_dir/deploy.sh" || { xm_error '下载失败或脚本超过 1 MiB，未修改安装。'; return 1; }
    sh -n "$update_dir/deploy.sh" || { xm_error '下载脚本语法无效，未修改安装。'; return 1; }
    runtime_sha=$(sed -n 's@^[[:space:]]*https://github.com/miaoshououdezhi/AI/archive/\([0-9a-f]\{40\}\)\.tar\.gz[[:space:]]*$@\1@p' "$update_dir/deploy.sh")
    [[ $runtime_sha =~ ^[0-9a-f]{40}$ ]] || { xm_error '下载脚本缺少唯一的本项目固定运行版本，未执行。'; return 1; }
    xm_info "项目 main 提交：$ref_sha"
    xm_info "部署脚本固定运行提交：$runtime_sha"
    xm_warning '仅更新管理脚本；保持现有核心及节点。失败会恢复管理代码，软件包副作用不能由代码备份撤销。'
    xm_confirm '获取并安装上述最新管理脚本？' || return 2
    xm_ready || return 1
    [[ $(sha256sum "$XM_STATE") == "$before_state" && $(sha256sum "$XM_BIN") == "$core_digest" ]] || { xm_error '确认期间核心或节点已变化，请重新执行更新。'; return 1; }
    # Only fixed, previously owned ordinary code files are backed up. Never
    # snapshot or overwrite node/core data when restoring manager code.
    for file in lib assets; do xm_path_no_links "$XM_HOME/$file" || { xm_error '管理代码目录含符号链接，拒绝更新。'; return 1; }; done
    mkdir "$update_dir/code" || return 1
    for file in "${code_files[@]}"; do
        xm_path_no_links "$XM_HOME/$file" || { xm_error '管理代码路径含符号链接，拒绝更新。'; return 1; }
        if [[ -e $XM_HOME/$file ]]; then
            [[ -f $XM_HOME/$file ]] || { xm_error '管理代码不是普通文件，拒绝更新。'; return 1; }
            if [[ -z $XM_ROOT && $(stat -c %u "$XM_HOME/$file") != 0 ]]; then xm_error '管理代码不属于 root，拒绝更新。'; return 1; fi
            if [[ $file == */* ]]; then mkdir -p "$update_dir/code/${file%/*}" || return 1; fi
            cp -p -- "$XM_HOME/$file" "$update_dir/code/$file" || return 1
        fi
    done
    code_state=$(find "$update_dir/code" -type f | wc -l) || return 1
    [[ $code_state -gt 0 ]] || { xm_error '没有可恢复的管理代码，拒绝更新。'; return 1; }
    xm_unlock
    xm_info '正在通过项目部署入口更新管理脚本。'
    executing=1
    if ! sh "$update_dir/deploy.sh"; then
        xm_lock || { xm_error "更新失败且无法取得恢复锁；代码备份保留于 $update_dir/code。"; preserve_backup=1; return 1; }
        for file in "${code_files[@]}"; do
            if [[ -f $update_dir/code/$file ]]; then
                xm_path_no_links "$XM_HOME/$file" && xm_atomic_copy "$update_dir/code/$file" "$XM_HOME/$file" "$(stat -c %a "$update_dir/code/$file")" || restore_failed=1
            elif [[ -e $XM_HOME/$file || -L $XM_HOME/$file ]]; then
                xm_path_no_links "$XM_HOME/$file" && [[ -f $XM_HOME/$file ]] && rm -f -- "$XM_HOME/$file" || restore_failed=1
            fi
        done
        if [[ $restore_failed == 1 ]]; then xm_error "更新失败，管理代码未完全恢复；备份保留于 $update_dir/code。"; preserve_backup=1
        else xm_error '更新失败，已恢复原管理代码；节点及核心数据未由恢复步骤改写。请检查上方安装日志。'; fi
        executing=0
        return 1
    fi
    executing=0
    if [[ $(sha256sum "$XM_BIN") != "$core_digest" ]]; then xm_error '管理脚本安装返回成功，但核心文件发生变化，请运行 xy diagnose 检查。'; return 1; fi
    if [[ $(sha256sum "$XM_STATE") != "$before_state" ]]; then xm_warning '更新期间节点状态发生变化，已保留当前状态；未覆盖可能的并发修改。'; fi
    xm_success '管理脚本更新完成。请重新运行 xy，加载新菜单和模块。'
)

xm_update_system() {
    (($# == 0)) || { xm_usage_error 'update-system 不接受参数。'; return 2; }
    xm_require_root || return 1
    [[ -z $XM_ROOT ]] || { xm_error 'XM_ROOT 隔离模式禁止更新宿主系统软件包。'; return 1; }
    platform_detect || return 1
    case $XM_OS in
        debian) xm_info "检测到 Debian ${XM_OS_VERSION}；将执行 apt-get --error-on=any update && DEBIAN_FRONTEND=noninteractive apt-get upgrade --with-new-pkgs -y。" ;;
        alpine) xm_info "检测到 Alpine ${XM_OS_VERSION}；将执行 apk update && apk upgrade。" ;;
        *) xm_error '不支持的系统，未执行更新。'; return 1 ;;
    esac
    xm_warning '仅升级当前软件仓库中的软件包；升级可能重启服务或需要稍后重启机器。脚本不会自动重启机器，系统包变更无法通用回滚。'
    xm_confirm '确认更新系统软件包？' || return 2
    # A managed installation shares this lock with scheduled updates and all
    # other manager mutations. Before installation there is no managed lock
    # directory; the platform's package-update lock still serializes runs.
    if [[ -e $XM_ETC || -L $XM_ETC ]]; then
        xm_owned "$XM_ETC" || { xm_error '系统更新锁目录不是本项目受管目录，拒绝继续。'; return 1; }
        xm_lock || return 1
    fi
    platform_system_update || return $?
    xm_success '系统软件包更新完成。'
}

xm_system_update_schedule() {
    local action=${1:-} period=${2:-} time=${3:-}
    case $action in
        status|disable) (($# == 1)) || { xm_usage_error 'system-update-schedule status/disable 不接受其他参数。'; return 2; } ;;
        set)
            (($# == 3)) && [[ $period == daily || $period == weekly || $period == monthly ]] && [[ $time =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] || {
                xm_usage_error '格式：system-update-schedule set daily|weekly|monthly HH:MM（00:00..23:59）。'; return 2;
            } ;;
        *) xm_usage_error 'system-update-schedule 仅支持 status、set PERIOD HH:MM 或 disable。'; return 2 ;;
    esac
    xm_require_root || return 1
    [[ -z $XM_ROOT ]] || { xm_error 'XM_ROOT 隔离模式禁止修改宿主定时任务。'; return 1; }
    if [[ $action == status ]]; then platform_detect && platform_system_update_schedule status; return $?; fi
    xm_ready || return 1
    if [[ $action == set ]]; then
        local description
        case $period in daily) description='每天' ;; weekly) description='每周一' ;; monthly) description='每月 1 日' ;; esac
        xm_warning '计划任务将自动升级当前软件仓库的软件包；升级可能重启服务或需要稍后重启机器，不会自动重启机器，也无法通用回滚。'
        xm_confirm "确认按本机时区${description} ${time} 自动更新系统软件包？" || return 2
    elif [[ $action == disable ]]; then
        xm_confirm '禁用系统软件包定时更新，改为仅手动执行？' || return 2
    fi
    # The OpenRC scheduler must not inherit the manager lock permanently.
    if [[ -n $XM_LOCK_FD ]]; then platform_system_update_schedule "$@" {XM_LOCK_FD}>&-; else platform_system_update_schedule "$@"; fi
}

xm_scheduled_system_update() {
    (($# == 0)) || { xm_usage_error 'scheduled-system-update 不接受参数。'; return 2; }
    xm_require_root || return 1
    [[ -z $XM_ROOT ]] || { xm_error 'XM_ROOT 隔离模式禁止更新宿主系统软件包。'; return 1; }
    xm_ready || return 1
    local schedule enabled period time timezone next due
    schedule=$(platform_system_update_schedule status) || return 1
    IFS=$'\t' read -r enabled period time timezone next <<< "$schedule"
    [[ $enabled == enabled ]] || { xm_error '系统软件包定时更新未启用，拒绝无确认执行。'; return 1; }
    due=$(platform_system_update_schedule_due "$period" "$time") || return 1
    case $due in
        due) ;;
        not-due) xm_info '当前计划时段未到或已错过，跳过系统软件包更新。'; return 0 ;;
        *) xm_error '系统软件包定时更新到期判断结果无效，拒绝执行。'; return 1 ;;
    esac
    platform_system_update || return $?
    xm_success '定时系统软件包更新完成。'
}

xm_dispatch() {
    local command=${1:-menu} result
    (($# == 0)) || shift
    case $command in
        help|-h|--help) xm_help ;;
        install) xm_install "$@" ;;
        upgrade) xm_upgrade "$@" ;;
        upgrade-extra) xm_upgrade_extra "$@" ;;
        update-manager) xm_update_manager "$@" ;;
        update-system) xm_update_system "$@" ;;
        system-update-schedule) xm_system_update_schedule "$@" ;;
        scheduled-system-update) xm_scheduled_system_update "$@" ;;
        rollback) xm_rollback "$@" ;;
        list) xm_list "$@" ;;
        add) xm_add "$@" ;;
        edit) xm_edit "$@" ;;
        route) xm_route "$@" ;;
        delete) xm_delete "$@" ;;
        share) xm_share "$@" ;;
        service) xm_service "$@" ;;
        schedule) xm_schedule "$@" ;;
        scheduled-restart) xm_scheduled_restart "$@" ;;
        logs) xm_logs "$@" ;;
        diagnose) xm_diagnose "$@" ;;
        export|backup) xm_backup "$@" ;;
        import|restore) xm_restore "$@" ;;
        uninstall) xm_uninstall "$@" ;;
        menu) (($# == 0)) || return 2; xm_menu ;;
        *) xm_usage_error "未知命令：$command" ;;
    esac
    result=$?
    xm_temp_cleanup; xm_work_end; xm_unlock
    return "$result"
}
# A selection holds the exact node JSON from the displayed snapshot. Recheck
# under the command lock so an ID reused/edited while reading cannot be acted on.
xm_selected_unchanged() {
    [[ -n ${XM_SELECTED_NODE:-} ]] || return 0
    local actual
    actual=$(jq -ec --arg id "$1" '.nodes[]|select(.id==$id)' "$XM_STATE") || { xm_error '节点列表已变化，请重新选择编号。'; return 1; }
    [[ $actual == "$XM_SELECTED_NODE" ]] || { xm_error '节点信息已变化，请重新选择编号。'; return 1; }
}
xm_node_type_label() {
    case $1 in vless-reality) printf reality ;; vless-xhttp) printf xhttp ;; shadowsocks) printf ss2022 ;; vless-ws) printf 'vless(ws)' ;; socks5) printf socks5 ;; anytls) printf anytls ;; hysteria2) printf hy2 ;; tuicv5) printf tuicv5 ;; *) printf unknown ;; esac
}
xm_node_summary() {
    local node=$1
    jq --arg kind "$(xm_node_type_label "$(jq -r .type <<< "$node")")" '[["名称",.name],["协议",$kind],["地址",.address],["端口",(.port|tostring)],["ID",.id]]' <<< "$node" | xm_ui_fields
}
xm_menu_node() {
    local action=$1 snapshot node XM_CHOICE selected_id XM_SELECTED_NODE title
    local -a nodes=()
    xm_menu_ready || return 1
    snapshot=$(jq -ec '.nodes' "$XM_STATE") || return 1
    mapfile -t nodes < <(jq -c '.[]' <<< "$snapshot")
    case $action in view) title='节点管理（查看/修改）' ;; share) title='分享链接' ;; delete) title='删除节点' ;; *) return 2 ;; esac
    xm_ui_heading "$title"
    if ((${#nodes[@]} == 0)); then xm_info '尚无节点，请先添加节点。'; return 0; fi
    local display number kind name address identity
    display=$(printf '%s' "$snapshot" | jq '[.[]|{id,type,name,address,port}]' | xm_ui_format nodes "$(xm_terminal_width)" 2>/dev/null) || { xm_error '节点列表显示失败。'; return 1; }
    while IFS=$'\t' read -r number kind name address identity; do
        printf '%s[%s]%s %s%s%s\n' "$XM_UI_BLUE" "$number" "$XM_UI_RESET" "$XM_UI_CYAN" "$kind" "$XM_UI_RESET" >&2
        printf '    %s名称%s  %s%s%s\n    %s地址%s  %s\n    %sID  %s  %s\n\n' "$XM_UI_CYAN" "$XM_UI_RESET" "$XM_UI_WHITE" "$name" "$XM_UI_RESET" "$XM_UI_CYAN" "$XM_UI_RESET" "$address" "$XM_UI_CYAN" "$XM_UI_RESET" "$identity" >&2
    done <<< "$display"
    xm_ui_item 0 '返回'
    xm_info "输入 1..${#nodes[@]} 选择对应节点；0 返回，:q 取消。"
    while :; do
        xm_read XM_CHOICE '节点编号' '0' || return 2
        [[ $XM_CHOICE != 0 ]] || return 0
        if [[ $XM_CHOICE =~ ^[1-9][0-9]{0,5}$ ]] && ((XM_CHOICE <= ${#nodes[@]})); then break; fi
        xm_error "请输入 1..${#nodes[@]} 的编号或 0。"
    done
    XM_SELECTED_NODE=${nodes[XM_CHOICE-1]}
    selected_id=$(jq -r .id <<< "$XM_SELECTED_NODE") || return 1
    # view also validates under lock, then releases it before rendering.
    xm_ready || { xm_unlock; return 1; }
    xm_selected_unchanged "$selected_id" || { xm_unlock; return 1; }
    xm_unlock
    xm_ui_heading "已选择节点 [$XM_CHOICE]"
    xm_node_summary "$XM_SELECTED_NODE"
    case $action in
        view) xm_menu_node_details "$XM_SELECTED_NODE" ;;
        share)
            xm_ui_heading '分享结果'
            xm_info '以下链接包含客户端秘密，请复制完整一行，勿公开。'
            printf '\n' >&2
            xm_dispatch share "$selected_id"
            local share_status=$?
            printf '\n' >&2
            return "$share_status" ;;
        delete) xm_dispatch delete "$selected_id" ;;
    esac
}
xm_schedule() {
    local action=${1:-status}
    case $action in
        status|disable) (($# == 1)) || return 2 ;;
        set) (($# == 2)) && [[ $2 =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] || { xm_usage_error '定时时间必须为 HH:MM，例如 04:00，范围 00:00..23:59。'; return 2; } ;;
        *) xm_usage_error 'schedule 仅支持 status、set HH:MM 或 disable。'; return 2 ;;
    esac
    xm_ready || return 1
    if [[ $action == set ]]; then xm_confirm "每天本机时区 $2 重启正在运行的核心？停止的核心将跳过。" || return 2; fi
    if [[ $action == disable ]]; then xm_confirm '禁用每天定时重启？' || return 2; fi
    # The long-lived OpenRC scheduler must never inherit the manager lock.
    if [[ -n $XM_LOCK_FD ]]; then platform_restart_schedule "$@" {XM_LOCK_FD}>&-; else platform_restart_schedule "$@"; fi
}
xm_scheduled_restart() {
    (($# == 0)) || return 2
    xm_ready || return 1
    local due_status=0
    platform_restart_schedule_due || due_status=$?
    case $due_status in
        0) ;;
        1) xm_info '定时重启已停用或已错过设定时间，跳过。'; return 0 ;;
        *) xm_error '无法确认定时重启计划，未操作服务。'; return 1 ;;
    esac
    local main_running=0 extra_running=0 failed=0
    main_running=$(xm_service_running main) || return 1
    if [[ -x $XM_EXTRA_BIN ]]; then extra_running=$(xm_service_running extra) || return 1; fi
    if [[ $main_running == 0 && $extra_running == 0 ]]; then xm_info '两个核心均未运行，跳过定时重启。'; return 0; fi
    xm_service_validate || return 1
    if [[ $main_running == 1 ]]; then xm_service_call restart && platform_health || failed=1; fi
    if [[ $extra_running == 1 ]]; then xm_extra_service_call restart && platform_extra_health || failed=1; fi
    if [[ $failed == 1 ]]; then xm_services_restore_running "$main_running" "$extra_running" || xm_error '定时重启回退失败。'; return 1; fi
    xm_success '已重启原本正在运行的核心，停止的核心保持停止。'
}
xm_menu_schedule() {
    local row enabled time timezone next XM_CHOICE XM_TIME status_label
    xm_ui_heading '定时重启核心'
    row=$(xm_dispatch schedule status) || return 1
    IFS=$'\t' read -r enabled time timezone next <<< "$row"
    status_label=已禁用; [[ $enabled != enabled ]] || status_label=已启用
    printf '当前：%s%s%s  ·  每天 %s%s%s  ·  本机时区 %s%s%s\n' "$XM_UI_GREEN" "$status_label" "$XM_UI_RESET" "$XM_UI_GREEN" "$time" "$XM_UI_RESET" "$XM_UI_YELLOW" "$timezone" "$XM_UI_RESET" >&2
    [[ $next == - ]] || xm_info "下次执行：$next"
    xm_info '每天按本机时区执行；只重启正在运行的核心，已停止则跳过。不会补执行错过的任务。'
    xm_ui_item 1 '设置 / 修改每日时间'; xm_ui_item 2 '禁用定时重启'; xm_ui_item 0 '返回'
    while :; do
        xm_read XM_CHOICE '选择操作' '0' || return 2
        case $XM_CHOICE in
            0) return 0 ;;
            2) xm_dispatch schedule disable; return $? ;;
            1)
                while :; do
                    xm_read XM_TIME '每日重启时间（24小时 HH:MM，例如 04:00）' '04:00' || return 2
                    [[ $XM_TIME =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] && break
                    xm_error '请输入 00:00..23:59，小时和分钟均须两位。'
                done
                xm_dispatch schedule set "$XM_TIME"; return $? ;;
            *) xm_error '请输入 0、1 或 2。' ;;
        esac
    done
}

xm_menu_system_update() {
    local row enabled period time timezone next XM_CHOICE XM_TIME label description
    xm_ui_heading '系统更新'
    row=$(xm_dispatch system-update-schedule status) || return 1
    IFS=$'\t' read -r enabled period time timezone next <<< "$row"
    case $period in
        manual) [[ $enabled == disabled ]] || { xm_error '系统更新计划状态无效。'; return 1; }; label='不定时（仅手动）' ;;
        daily|weekly|monthly)
            case $period in daily) description='每天' ;; weekly) description='每周一' ;; monthly) description='每月 1 日' ;; esac
            case $enabled in
                enabled) label="${description} ${time}（本机时区 ${timezone}）" ;;
                disabled) label="已配置${description} ${time}，任务未运行"; xm_warning '请重新设置系统更新计划，或查看专属调度日志。' ;;
                *) xm_error '系统更新计划状态无效。'; return 1 ;;
            esac ;;
        *) xm_error '系统更新计划格式无效。'; return 1 ;;
    esac
    xm_info "当前计划：$label"
    if [[ $enabled == enabled && $next != - && -n $next ]]; then xm_info "下次执行：$next"; fi
    xm_info '计划任务按本机时区执行，不补跑错过的任务；首次安装默认不定时。'
    xm_ui_item 1 '立即更新'; xm_ui_item 2 '每天更新'; xm_ui_item 3 '每周更新'
    xm_ui_item 4 '每月更新'; xm_ui_item 5 '不定时（仅手动）'; xm_ui_item 0 '返回'
    while :; do
        xm_read XM_CHOICE '选择操作' '0' || return 2
        case $XM_CHOICE in
            0) return 0 ;;
            1) xm_dispatch update-system; return $? ;;
            5) xm_dispatch system-update-schedule disable; return $? ;;
            2|3|4)
                case $XM_CHOICE in 2) period=daily; description='每天' ;; 3) period=weekly; description='每周一' ;; 4) period=monthly; description='每月 1 日' ;; esac
                while :; do
                    xm_read XM_TIME "${description}更新时间（24小时 HH:MM）" '04:00' || return 2
                    [[ $XM_TIME =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] && break
                    xm_error '请输入 00:00..23:59，小时和分钟均须两位。'
                done
                xm_dispatch system-update-schedule set "$period" "$XM_TIME"; return $? ;;
            *) xm_error '请输入 0..5。' ;;
        esac
    done
}

xm_menu_ready() {
    # Check installation before requesting secrets/network defaults. Release the
    # lock during human input; CLI mutation rechecks everything under its own lock.
    xm_ready || { xm_unlock; return 1; }
    xm_unlock
}
xm_menu_validate_field() {
    local field=$1 value=$2 candidate
    if [[ $field == port ]]; then
        [[ $value =~ ^[1-9][0-9]{0,4}$ ]] || { xm_error '端口必须为 1..65535 整数，不接受前导零。'; return 1; }
        candidate=$(jq -c --argjson port "$value" '.port=$port' <<< "$XM_MENU_NODE") || return 1
    else
        candidate=$(printf '%s\0' "$XM_MENU_NODE" "$value" | jq -Rsc --arg field "$field" 'split("\u0000") as $data | ($data[0]|fromjson) | .[$field]=$data[1]') || return 1
    fi
    protocol_validate_node "$candidate" || return 1
    if [[ $field == id ]]; then
        jq -e --arg id "$value" '.nodes|all(.id!=$id)' "$XM_STATE" >/dev/null || { xm_error '该节点 ID 已存在，请重新输入。'; return 1; }
    elif [[ $field == name || $field == path ]]; then
        jq -e --arg field "$field" --arg value "$value" '.nodes|all(.[$field]!=$value)' "$XM_STATE" >/dev/null || { xm_error '该名称或路径已存在，请重新输入。'; return 1; }
    elif [[ $field == port ]]; then
        jq -e --argjson port "$value" '.nodes|all(.port!=$port)' "$XM_STATE" >/dev/null && platform_port_available "$value" || {
            xm_error '该端口已占用，请重新输入。'; return 1;
        }
    fi
    xm_node_unique_secrets "$candidate" || return 1
    XM_MENU_NODE=$candidate
}
xm_menu_field() {
    local variable=$1 field=$2 prompt=$3 default=${4:-} display=${5:-${4:-}} XM_INPUT
    while :; do
        xm_read XM_INPUT "$prompt" "$default" "$display" || return 2
        xm_menu_validate_field "$field" "$XM_INPUT" || continue
        printf -v "$variable" '%s' "$XM_INPUT"
        return 0
    done
}
xm_menu_address() {
    local variable=$1 XM_INPUT
    while :; do
        xm_read XM_INPUT '对外地址' '' '回车自动探测公网 IP；也可输入 IP/域名' || return 2
        if [[ -z $XM_INPUT ]]; then
            xm_info '正在探测公网地址…'
            XM_INPUT=$(platform_public_ip) || { xm_error '公网地址探测失败，请手动输入 IP/域名，或 :q 取消。'; continue; }
        fi
        xm_menu_validate_field address "$XM_INPUT" || continue
        printf -v "$variable" '%s' "$XM_INPUT"
        xm_info "对外地址：$XM_INPUT"
        return 0
    done
}
xm_menu_password() {
    local variable=$1 default=$2 XM_INPUT
    while :; do
        xm_read_secret XM_INPUT '节点密码/主密钥' "$default" || return 2
        xm_menu_validate_field password "$XM_INPUT" || continue
        printf -v "$variable" '%s' "$XM_INPUT"
        return 0
    done
}
xm_menu_xhttp_options() {
    local current=$1 key next XM_INPUT XM_VALUE
    while :; do
        xm_info "当前 XHTTP 传输参数 $current"
        xm_ui_item 1 'Host（域名或 IPv4）'
        xm_ui_item 2 'xPaddingBytes（1..8192，例如 100-1000）'
        xm_ui_item 3 'noGRPCHeader（true / false）'
        xm_ui_item 4 'noSSEHeader（true / false）'
        xm_ui_item 0 '完成'
        xm_read XM_INPUT '选择字段，或粘贴完整 JSON 对象' 0 || return 2
        case $XM_INPUT in
            0) printf '%s\n' "$current"; return 0 ;;
            1) key=host ;; 2) key=xPaddingBytes ;; 3) key=noGRPCHeader ;; 4) key=noSSEHeader ;;
            *) next=$(protocol_xhttp_options "$XM_INPUT") || continue
               current=$next; continue ;;
        esac
        while :; do
            xm_read XM_VALUE "$key（输入 - 恢复默认）" "$(jq -r --arg k "$key" 'if has($k) then .[$k]|tostring else "-" end' <<< "$current")" || return 2
            next=$(jq -c --arg k "$key" --arg v "$XM_VALUE" '
                if $v=="-" then del(.[$k])
                elif ($k=="noGRPCHeader" or $k=="noSSEHeader") and ($v=="true" or $v=="false") then .[$k]=($v=="true")
                else .[$k]=$v end' <<< "$current") || return 1
            if next=$(protocol_xhttp_options "$next"); then current=$next; break; fi
        done
    done
}
xm_menu_enc_mode() {
    local default=${1:-none}
    while :; do
        xm_read XM_ENC_MODE 'ENC（none 关闭，auto 生成 X25519 参数对，manual 输入已有参数对）' "$default" || return 2
        case $XM_ENC_MODE in none|auto|manual) return 0 ;; keep) [[ $default == keep ]] && return 0 ;; esac
        xm_error '请输入提示中的 ENC 选项。'
    done
}
xm_menu_enc_candidate() {
    local status
    while :; do
        protocol_set_enc "$1" "$2" && return 0
        status=$?
        [[ $2 == manual && $status != 2 ]] || return "$status"
        xm_error '请重新输入配对的 ENC 参数，或输入 :q 取消。'
    done
}
xm_menu_finish_xhttp() {
    local XM_ENC_MODE options candidate
    options=$(xm_menu_xhttp_options '{}') || return 2
    [[ $options == '{}' ]] || set -- "$@" "$options"
    xm_menu_enc_mode || return 2
    if [[ $XM_ENC_MODE == manual ]]; then
        candidate=$(xm_menu_enc_candidate "$XM_MENU_NODE" manual) || return $?
        xm_dispatch add "$@" --enc manual < <(jq -r '.decryption,.encryption' <<< "$candidate")
    else
        [[ $XM_ENC_MODE == none ]] || set -- "$@" --enc "$XM_ENC_MODE"
        xm_dispatch add "$@"
    fi
}
xm_menu_add() {
    local XM_CHOICE XM_ID XM_NAME XM_PORT XM_ADDRESS XM_SNI XM_TARGET XM_PATH XM_MODE XM_PASSWORD XM_CERT XM_KEY XM_USERNAME XM_METHOD
    local XM_MENU_NODE XM_INPUT suffix prefix default_id default_name default_port default_password type attempts
    xm_menu_ready || return 1
    xm_ui_heading '添加节点'
    xm_ui_item 1 'VLESS REALITY Vision'
    xm_ui_item 2 'VLESS XHTTP + REALITY'
    xm_ui_item 3 'Shadowsocks 2022'
    xm_ui_item 4 'VLESS WebSocket + TLS'
    xm_ui_item 5 'Hysteria2 / HY2（Xray）'
    xm_ui_item 6 'SOCKS5（账号密码认证）'
    xm_ui_item 7 'VLESS XHTTP + TLS（自备证书）'
    printf '\n' >&2; xm_ui_item 0 '返回'
    xm_info '回车使用方括号中的默认值；任意字段输入 :q 取消。'
    while :; do
        xm_read XM_CHOICE '选择协议' '1' || return 2
        case $XM_CHOICE in 0) return 0 ;; 1) type=vless-reality; prefix=REALITY; break ;; 2) type=vless-xhttp; prefix=XHTTP; break ;; 3) type=shadowsocks; prefix=SS2022; break ;; 4) type=vless-ws; prefix=WS; break ;; 5) type=hysteria2; prefix=HY2; break ;; 6) type=socks5; prefix=SOCKS5; break ;; 7) type=vless-xhttp-tls; prefix=XHTTP; break ;; *) xm_error '请输入 0..7。' ;; esac
    done
    [[ $type != hysteria2 ]] || xm_hy2_core_ready || return 1
    default_id=
    for ((attempts=0; attempts<16; attempts++)); do
        suffix=$(openssl rand -hex 4) || return 1
        default_id="node-$suffix"
        jq -e --arg id "$default_id" --arg name "${prefix}-${suffix}" '.nodes|all(.id!=$id and .name!=$name)' "$XM_STATE" >/dev/null && break
        default_id=
    done
    [[ -n $default_id ]] || { xm_error '随机 ID 生成失败，请重试。'; return 1; }
    default_name="${prefix}-${suffix}"
    default_port=$(platform_random_port "$XM_STATE") || { default_port=; xm_info '随机端口获取失败，请手动指定可用端口。'; }
    # A valid synthetic SS node reuses the authoritative protocol checks for
    # common fields. It does not create a listener or write any state.
    xm_menu_draft shadowsocks "$default_id" "$default_name" "${default_port:-1024}" localhost || return 1
    printf '\n' >&2
    xm_menu_field XM_ID id '节点 ID' "$default_id" || return 2
    xm_menu_field XM_NAME name '显示名称' "$default_name" || return 2
    xm_menu_field XM_PORT port '监听端口' "$default_port" "${default_port:-需手动输入；:q 取消}" || return 2
    xm_menu_address XM_ADDRESS || return 2
    case $type in
        vless-reality)
            xm_menu_draft "$type" "$XM_ID" "$XM_NAME" "$XM_PORT" "$XM_ADDRESS" genshin.hoyoverse.com genshin.hoyoverse.com:443 || return 1
            xm_menu_field XM_SNI sni 'REALITY SNI（域名/IPv4）' 'genshin.hoyoverse.com' || return 2
            XM_TARGET="${XM_SNI}:443"
            xm_menu_validate_field target "$XM_TARGET" || return 1
            xm_info "REALITY 目标自动设置为 ${XM_TARGET}；需要其他目标时可在节点更多配置中修改。"
            xm_info 'UUID、REALITY 密钥与 ShortID 已随机生成，秘密保持隐藏。'
            xm_dispatch add "$type" "$XM_ID" "$XM_NAME" "$XM_PORT" "$XM_ADDRESS" "$XM_SNI" "$XM_TARGET" "$(jq -r .uuid <<< "$XM_MENU_NODE")" "$(jq -r .private_key <<< "$XM_MENU_NODE")" "$(jq -r .public_key <<< "$XM_MENU_NODE")" "$(jq -r .short_id <<< "$XM_MENU_NODE")"
            ;;
        vless-xhttp)
            for ((attempts=0; attempts<16; attempts++)); do
                XM_PATH="/$(openssl rand -hex 8)" || return 1
                jq -e --arg path "$XM_PATH" '.nodes|all(.path!=$path)' "$XM_STATE" >/dev/null && break
                XM_PATH=
            done
            [[ -n $XM_PATH ]] || { xm_error '随机路径生成失败，请重试。'; return 1; }
            xm_menu_draft "$type" "$XM_ID" "$XM_NAME" "$XM_PORT" "$XM_ADDRESS" genshin.hoyoverse.com genshin.hoyoverse.com:443 "$XM_PATH" packet-up || return 1
            xm_menu_field XM_SNI sni 'REALITY SNI（域名/IPv4）' 'genshin.hoyoverse.com' || return 2
            XM_TARGET="${XM_SNI}:443"
            xm_menu_validate_field target "$XM_TARGET" || return 1
            xm_info "REALITY 目标自动设置为 ${XM_TARGET}；需要其他目标时可在节点更多配置中修改。"
            xm_menu_field XM_PATH path 'XHTTP 路径（/开头，字母数字/_-）' "$XM_PATH" || return 2
            xm_menu_field XM_MODE mode 'XHTTP 模式（auto/packet-up/stream-up/stream-one）' packet-up || return 2
            xm_info 'UUID、REALITY 密钥与 ShortID 已随机生成，秘密保持隐藏。'
            xm_menu_finish_xhttp "$type" "$XM_ID" "$XM_NAME" "$XM_PORT" "$XM_ADDRESS" "$XM_SNI" "$XM_TARGET" "$XM_PATH" "$XM_MODE" "$(jq -r .uuid <<< "$XM_MENU_NODE")" "$(jq -r .private_key <<< "$XM_MENU_NODE")" "$(jq -r .public_key <<< "$XM_MENU_NODE")" "$(jq -r .short_id <<< "$XM_MENU_NODE")"
            ;;
        socks5)
            xm_menu_draft "$type" "$XM_ID" "$XM_NAME" "$XM_PORT" "$XM_ADDRESS" || return 1
            xm_menu_field XM_USERNAME username '认证用户名（3..64字母数字_-）' "$(jq -r .username <<< "$XM_MENU_NODE")" || return 2
            xm_menu_password XM_PASSWORD "$(jq -r .password <<< "$XM_MENU_NODE")" || return 2
            xm_dispatch add "$type" "$XM_ID" "$XM_NAME" "$XM_PORT" "$XM_ADDRESS" "$XM_USERNAME" "$XM_PASSWORD"
            ;;
        vless-ws|hysteria2|vless-xhttp-tls)
            xm_warning '需要有效证书及匹配私钥，SAN须包含TLS SNI；不自动跳过客户端证书验证。'
            while :; do
                xm_read XM_SNI 'TLS SNI（证书SAN中的域名/IP）' "$XM_ADDRESS" || return 2
                xm_read XM_CERT '证书绝对路径' '/etc/ssl/xray/fullchain.pem' || return 2
                xm_read XM_KEY '匹配私钥绝对路径' '/etc/ssl/xray/private.key' || return 2
                if [[ $type == vless-xhttp-tls ]]; then
                    XM_PATH="/$(openssl rand -hex 8)" || return 1
                    xm_menu_draft "$type" "$XM_ID" "$XM_NAME" "$XM_PORT" "$XM_ADDRESS" "$XM_SNI" "$XM_PATH" packet-up "$XM_CERT" "$XM_KEY" && break
                elif [[ $type == vless-ws ]]; then
                    XM_PATH="/$(openssl rand -hex 8)" || return 1
                    xm_menu_draft "$type" "$XM_ID" "$XM_NAME" "$XM_PORT" "$XM_ADDRESS" "$XM_SNI" "$XM_PATH" "$XM_CERT" "$XM_KEY" && break
                else
                    xm_menu_draft "$type" "$XM_ID" "$XM_NAME" "$XM_PORT" "$XM_ADDRESS" "$XM_SNI" "$XM_CERT" "$XM_KEY" && break
                fi
                xm_warning 'TLS参数或证书无效，请重新输入；:q可取消。'
            done
            case $type in
                vless-xhttp-tls)
                    xm_menu_field XM_PATH path 'XHTTP 路径（/开头，字母数字/_-）' "$XM_PATH" || return 2
                    xm_menu_field XM_MODE mode 'XHTTP 模式（auto/packet-up/stream-up/stream-one）' packet-up || return 2
                    xm_menu_finish_xhttp "$type" "$XM_ID" "$XM_NAME" "$XM_PORT" "$XM_ADDRESS" "$XM_SNI" "$XM_PATH" "$XM_MODE" "$XM_CERT" "$XM_KEY" ;;
                vless-ws)
                    xm_menu_field XM_PATH path 'WS路径（/开头，字母数字/_-）' "$XM_PATH" || return 2
                    xm_dispatch add "$type" "$XM_ID" "$XM_NAME" "$XM_PORT" "$XM_ADDRESS" "$XM_SNI" "$XM_PATH" "$XM_CERT" "$XM_KEY" "$(jq -r .uuid <<< "$XM_MENU_NODE")" ;;
                hysteria2)
                    xm_menu_password XM_PASSWORD "$(jq -r .password <<< "$XM_MENU_NODE")" || return 2
                    xm_dispatch add "$type" "$XM_ID" "$XM_NAME" "$XM_PORT" "$XM_ADDRESS" "$XM_SNI" "$XM_CERT" "$XM_KEY" "$XM_PASSWORD" ;;
            esac
            ;;
        shadowsocks)
            xm_ui_heading 'SS2022 加密方式'
            xm_ui_item 1 'AES-128-GCM（2022）'
            xm_ui_item 2 'AES-256-GCM（2022）'
            while :; do
                xm_read XM_CHOICE '加密方式编号' 1 || return 2
                case $XM_CHOICE in
                    1) XM_METHOD=2022-blake3-aes-128-gcm; break ;;
                    2) XM_METHOD=2022-blake3-aes-256-gcm; break ;;
                    *) xm_error '请选择 1 或 2，:q 取消。' ;;
                esac
            done
            xm_menu_draft "$type" "$XM_ID" "$XM_NAME" "$XM_PORT" "$XM_ADDRESS" '' "$XM_METHOD" || return 1
            xm_info "已选择 $XM_METHOD；回车使用对应长度的随机主密钥。"
            default_password=$(jq -r .password <<< "$XM_MENU_NODE") || return 1
            xm_menu_password XM_PASSWORD "$default_password" || return 2
            xm_dispatch add "$type" "$XM_ID" "$XM_NAME" "$XM_PORT" "$XM_ADDRESS" "$XM_PASSWORD" "$XM_METHOD"
            ;;
    esac
}
xm_menu_upgrade() {
    local releases channel tag published extra XM_CHOICE XM_VERSION XM_CONFIRM current selected_label index category_count display_date
    local -a tags=() labels=() dates=()
    xm_menu_ready || return 1
    current=$(jq -r .core_version "$XM_STATE") || return 1
    xm_ui_heading '升级 Xray 核心'
    xm_info "当前版本：$current"
    xm_info '正在获取官方正式版与预览版…'
    if releases=$(platform_release_choices); then
        for selected_label in stable preview; do
            category_count=0
            while IFS=$'\t' read -r channel tag published extra; do
                [[ $channel == "$selected_label" && $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ && $published =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ && -z $extra ]] || continue
                ((category_count < 2)) || continue
                tags+=("$tag"); labels+=("$channel"); dates+=("$published")
                category_count=$((category_count+1))
            done <<< "$releases"
        done
    else
        xm_error '版本列表获取失败，可手动输入版本或返回。'
    fi
    printf '\n' >&2
    for ((index=0; index<${#tags[@]}; index++)); do
        selected_label='正式版'; [[ ${labels[index]} != preview ]] || selected_label='预览版'
        xm_ui_item "$((index+1))" "${tags[index]}  ·  $selected_label"
        display_date=${dates[index]%Z}
        printf '        发布：%s UTC\n\n' "${display_date/T/ }" >&2
    done
    xm_ui_item m '手动输入版本'
    if [[ -x $XM_EXTRA_BIN ]]; then xm_ui_item s '升级历史节点辅助核心（sing-box）'; fi
    xm_ui_item 0 '返回'
    while :; do
        xm_read XM_CHOICE '选择版本' '0' || return 2
        case $XM_CHOICE in
            0) return 0 ;;
            s|S) xm_dispatch upgrade-extra; return $? ;;
            m|M)
                while :; do
                    xm_read XM_VERSION '目标版本（例 v26.11.9）' '' ':q 返回' || return 2
                    xm_version_valid "$XM_VERSION" && break
                done
                selected_label='手动指定版本'; break ;;
            *)
                if [[ $XM_CHOICE =~ ^[1-9][0-9]{0,2}$ ]] && ((XM_CHOICE <= ${#tags[@]})); then
                    index=$((XM_CHOICE-1)); XM_VERSION=${tags[index]}; selected_label='正式版'; [[ ${labels[index]} != preview ]] || selected_label='预览版'; break
                fi
                xm_error '请输入列表编号、m、s 或 0。'
                ;;
        esac
    done
    printf '\n' >&2
    xm_info "将核心从 $current 升级到 $XM_VERSION（$selected_label）。"
    xm_info '确认后才下载和切换核心；失败会按原有事务回退。'
    xm_read XM_CONFIRM '确认升级？输入 y/yes（不区分大小写），其他输入取消' 'no' || return 2
    xm_yes "$XM_CONFIRM" || { xm_info '已取消升级。'; return 2; }
    xm_dispatch upgrade "$XM_VERSION"
}
xm_menu_service() {
    local XM_CHOICE action
    xm_menu_ready || return 1
    xm_ui_heading '服务操作'
    xm_ui_item 1 '启动'; xm_ui_item 2 '停止'; xm_ui_item 3 '重启'
    printf '\n' >&2
    xm_ui_item 4 '状态'; xm_ui_item 5 '开机启动'; xm_ui_item 6 '取消开机启动'
    printf '\n' >&2; xm_ui_item 7 '定时重启核心'; xm_ui_item 0 '返回'
    while :; do
        xm_read XM_CHOICE '选择操作' '0' || return 2
        case $XM_CHOICE in 0) return 0 ;; 1) action=start; break ;; 2) action=stop; break ;; 3) action=restart; break ;; 4) action=status; break ;; 5) action=enable; break ;; 6) action=disable; break ;; 7) xm_menu_schedule; return $? ;; *) xm_error '请输入 0..7。' ;; esac
    done
    xm_dispatch service "$action"
}
xm_menu_system_info() {
    local width=$1 raw formatted key value
    raw=$(platform_system_info 2>/dev/null) || raw=
    formatted=$(printf '%s\n' "$raw" | xm_ui_format overview "$width" 2>/dev/null) || formatted=
    if [[ -z $formatted ]]; then formatted=$'OS\t未知\nHost\t未知\nKernel\t未知\nCPU\t未知\nMemory\t未知\nDisk\t未知'; fi
    while IFS=$'\t' read -r key value; do
        printf '  %s%-6s%s %s%s\n' "$XM_UI_BLUE" "$key" "$XM_UI_GREEN" "$value" "$XM_UI_RESET" >&2
    done <<< "$formatted"
}
xm_menu_logs() {
    local XM_CHOICE source
    xm_ui_heading '查看日志'
    xm_ui_item 1 '主核日志'; xm_ui_item 2 '辅核日志'
    xm_ui_item 3 '更新日志'; xm_ui_item 4 '重启日志'; xm_ui_item 0 '返回'
    while :; do
        xm_read XM_CHOICE '选择日志来源' 1 || return 2
        case $XM_CHOICE in
            0) return 0 ;; 1) source=main; break ;; 2) source=extra; break ;;
            3) source=update; break ;; 4) source=restart; break ;;
            *) xm_error '请输入 0..4。' ;;
        esac
    done
    xm_dispatch logs "$source"
}
xm_menu_render() {
    local version='未安装' count=0 status='未运行' width status_color=$XM_UI_YELLOW
    width=$(xm_terminal_width)
    if [[ -f $XM_STATE ]] && command -v jq >/dev/null 2>&1; then
        # Never render untrusted state text as ANSI: version has a strict alphabet.
        version=$(jq -r '.core_version | select(type=="string" and test("^v[0-9]+\\.[0-9]+\\.[0-9]+$"))' "$XM_STATE" 2>/dev/null)
        [[ -n $version ]] || { version='状态异常'; status_color=$XM_UI_RED; }
        count=$(jq '.nodes|length' "$XM_STATE" 2>/dev/null); [[ $count =~ ^[0-9]+$ ]] || count='?'
        if platform_detect >/dev/null 2>&1; then
            local running
            if running=$(xm_service_running main 2>/dev/null); then
                if [[ $running == 1 ]]; then status='运行中'; status_color=$XM_UI_GREEN; fi
            else status='状态未知'; status_color=$XM_UI_RED; fi
        else status='状态未知'; status_color=$XM_UI_RED; fi
    fi
    printf '\n' >&2
    if [[ $width =~ ^[0-9]+$ && $width -lt 60 ]]; then printf '%sXray 管理%s\n' "$XM_UI_BOLD" "$XM_UI_RESET" >&2; else printf '%s━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━\n  Xray 管理  ·  xray-manager\n━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━%s\n' "$XM_UI_BOLD" "$XM_UI_RESET" >&2; fi
    xm_menu_system_info "$width"
    printf '\n  %s核心 %s%s\n  %s节点 %s%s  ·  %s%s%s\n' "$XM_UI_CYAN" "$XM_UI_GREEN" "$version" "$XM_UI_CYAN" "$XM_UI_GREEN" "$count" "$status_color" "$status" "$XM_UI_RESET" >&2
    local wide=0
    [[ $width -lt 60 ]] || wide=1
    printf '\n%s核心管理%s\n' "$XM_UI_CYAN" "$XM_UI_RESET" >&2
    if [[ $wide == 1 ]]; then xm_ui_pair 1 '安装核心' 2 '版本升级'; xm_ui_pair 3 '核心回退' 4 '脚本更新'
    else xm_ui_item 1 '安装核心'; xm_ui_item 2 '版本升级'; xm_ui_item 3 '核心回退'; xm_ui_item 4 '脚本更新'; fi
    xm_ui_item 5 '系统更新'
    printf '\n%s节点管理%s\n' "$XM_UI_CYAN" "$XM_UI_RESET" >&2
    if [[ $wide == 1 ]]; then xm_ui_pair 6 '节点管理' 7 '添加节点'; xm_ui_pair 8 '删除节点' 9 '分享链接'
    else xm_ui_item 6 '节点管理'; xm_ui_item 7 '添加节点'; xm_ui_item 8 '删除节点'; xm_ui_item 9 '分享链接'; fi
    printf '\n%s运行维护%s\n' "$XM_UI_CYAN" "$XM_UI_RESET" >&2
    if [[ $wide == 1 ]]; then xm_ui_pair 10 '服务操作' 11 '查看日志'; else xm_ui_item 10 '服务操作'; xm_ui_item 11 '查看日志'; fi
    xm_ui_item 12 '运行诊断'
    printf '\n%s数据管理%s\n' "$XM_UI_CYAN" "$XM_UI_RESET" >&2
    if [[ $wide == 1 ]]; then xm_ui_pair 13 '导出配置' 14 '导入配置'; else xm_ui_item 13 '导出配置'; xm_ui_item 14 '导入配置'; fi
    printf '\n%s危险操作%s\n' "$XM_UI_BLUE" "$XM_UI_RESET" >&2
    xm_ui_item 15 '完全卸载'
    printf '\n' >&2; xm_ui_item 0 '退出脚本'
    printf '\n' >&2
}

xm_menu() {
    local XM_CHOICE XM_FILE
    xm_require_root || return 1
    xm_ui_init
    while :; do
        xm_menu_render
        xm_read XM_CHOICE '选择菜单编号' '0' || { xm_info '输入结束或已取消，已退出。'; return 0; }
        case $XM_CHOICE in
            0) return 0 ;;
            1) xm_dispatch install ;;
            2) xm_menu_upgrade ;;
            3) xm_dispatch rollback ;;
            4) xm_dispatch update-manager && return 0 ;;
            5) xm_menu_system_update ;;
            6) xm_menu_node view ;;
            7) xm_menu_add ;;
            8) xm_menu_node delete ;;
            9) xm_menu_node share ;;
            10) xm_menu_service ;;
            11) xm_menu_logs ;;
            12) xm_dispatch diagnose ;;
            13) xm_menu_ready && xm_read XM_FILE '导出配置绝对路径' "/root/xray-manager-export-$(date +%Y%m%d-%H%M%S).json" && xm_dispatch export "$XM_FILE" ;;
            14) xm_menu_ready && xm_read XM_FILE '导入配置绝对路径' '' '选择已有导出文件；:q 取消' && xm_dispatch import "$XM_FILE" ;;
            15) xm_dispatch uninstall && { xm_pause; return 0; } ;;
            *) xm_error '选择无效，请输入菜单编号。' ;;
        esac
        xm_pause
        # Non-TTY input is never consumed by the return prompt.
    done
}
xm_main() {
    umask 077
    xm_ui_init
    if [[ ${1:-} == --yes ]]; then XM_YES=1; shift; fi
    if [[ ${1:-} == -- ]]; then shift; fi
    xm_dispatch "$@"
}
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then xm_main "$@"; exit $?; fi
