#!/usr/bin/env bash
# Interaction regressions use real protocol validators and mock only external
# discovery/service mutation. No network queries or actual service operations.
set -u
if (( BASH_VERSINFO[0] < 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] < 4) )); then printf 'SKIP: Bash >=4.4 required\n' >&2; exit 77; fi
TEST_REPO=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
TEST_ROOT=$(mktemp -d)
TEST_ROOT=$(cd "$TEST_ROOT" && pwd -P)
export XM_ROOT=$TEST_ROOT/root
# shellcheck source=../xray-manager.sh
source "$TEST_REPO/xray-manager.sh"
trap 'state_exit_cleanup $?; rm -rf -- "$TEST_ROOT"' EXIT
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }
pass() { printf 'PASS: %s\n' "$*"; }
mkdir -p "$XM_ETC"
state_empty v26.3.27 > "$XM_STATE"
# Mock only the external core key-generation command; OpenSSL produces fresh
# cryptographically valid X25519 pairs, then real protocol validators check them.
# Real Xray native/transport checks are in tests/test-xhttp.sh, not this fixture.
cat > "$TEST_ROOT/key-core" <<'KEYCORE'
#!/usr/bin/env python3
import base64,subprocess,sys
if sys.argv[1:] != ["x25519"]:
    sys.exit(2)
private=subprocess.check_output(["openssl","genpkey","-algorithm","X25519","-outform","DER"],stderr=subprocess.DEVNULL)
public=subprocess.check_output(["openssl","pkey","-inform","DER","-pubout","-outform","DER"],input=private,stderr=subprocess.DEVNULL)
def encode(data):return base64.urlsafe_b64encode(data[-32:]).decode().rstrip("=")
print("PrivateKey: "+encode(private))
print("Password (PublicKey): "+encode(public))
KEYCORE
chmod 0700 "$TEST_ROOT/key-core"
export XRAY_BIN="$TEST_ROOT/key-core"
TEST_CALL="$TEST_ROOT/call.json"
TEST_READY_FAIL=0; TEST_IP_FAIL=0; TEST_PORT_FAIL=0; TEST_RELEASE_FAIL=0
xm_ready() { [[ $TEST_READY_FAIL == 0 ]]; }
platform_random_port() { [[ $TEST_PORT_FAIL == 0 ]] || return 1; printf '25001\n'; }
platform_port_available() { [[ $1 != 25002 ]]; }
platform_public_ip() { [[ $TEST_IP_FAIL == 0 ]] || return 1; printf '8.8.8.8\n'; }
platform_release_choices() {
    [[ $TEST_RELEASE_FAIL == 0 ]] || return 1
    printf 'stable\tv26.10.2\t2026-10-02T06:00:00Z\nstable\tv26.9.1\t2026-09-01T10:00:00Z\npreview\tv26.10.3\t2026-10-03T07:00:00Z\npreview\tv26.10.1\t2026-10-01T11:00:00Z\n'
}
# Encode arguments as data on stdin. A random legal Base64URL key can start
# with '-' and must never be interpreted as a jq option or exposed in argv.
xm_dispatch() { printf '%s\0' "$@" | jq -Rs 'split("\u0000")[:-1]' > "$TEST_CALL"; }
for TEST_ENCODING_CASE in {1..64}; do
    xm_dispatch add "-B${TEST_ENCODING_CASE}" '' '--help' '-n' || fail 'fixture argument encoding'
    jq -e --arg expected "-B${TEST_ENCODING_CASE}" '.==["add",$expected,"","--help","-n"]' "$TEST_CALL" >/dev/null || fail 'fixture leading-dash/empty roundtrip'
done
pass '64 fixture argument roundtrips preserve leading dashes and empty values'


printf '3\n\n\n\n\n\n\n' > "$TEST_ROOT/input"
xm_menu_add < "$TEST_ROOT/input" > "$TEST_ROOT/stdout" 2> "$TEST_ROOT/default.log" || fail 'default SS creation'
jq -e '.[0]=="add" and .[1]=="shadowsocks" and (.[2]|test("^node-[0-9a-f]{8}$")) and (.[3]|test("^SS2022-[0-9a-f]{8}$")) and .[4]=="25001" and .[5]=="8.8.8.8"' "$TEST_CALL" >/dev/null || fail 'random defaults not accepted'
mapfile -t TEST_ARGS < <(jq -r '.[]' "$TEST_CALL")
protocol_new "${TEST_ARGS[@]:1}" > "$TEST_ROOT/node.json" || fail 'generated default node invalid'
TEST_PASSWORD=$(jq -r .password "$TEST_ROOT/node.json")
if grep -Fq "$TEST_PASSWORD" "$TEST_ROOT/default.log" "$TEST_ROOT/stdout"; then fail 'default secret leaked'; fi
pass 'Enter accepts random ID/name/free port/secret and discovers public IP without leaking secret'

printf '3\n--invalid\ncustom-a\nname\n0\n25002\n25001\nbad/path\n8.8.4.4\n1\nshort\n\n' > "$TEST_ROOT/input"
xm_menu_add < "$TEST_ROOT/input" > "$TEST_ROOT/stdout" 2> "$TEST_ROOT/retry.log" || fail 'field validation retries'
jq -e '.[2]=="custom-a" and .[3]=="name" and .[4]=="25001" and .[5]=="8.8.4.4"' "$TEST_CALL" >/dev/null || fail 'retry accepted wrong fields'
grep -q '端口' "$TEST_ROOT/retry.log" && grep -q 'ID' "$TEST_ROOT/retry.log" || fail 'missing immediate field feedback'
pass 'invalid ID, zero/occupied port, address and SS password re-prompt their field'

TEST_IP_FAIL=1; TEST_PORT_FAIL=1
printf '3\n\n\n25001\n\n8.8.4.4\n\n\n' > "$TEST_ROOT/input"
xm_menu_add < "$TEST_ROOT/input" > "$TEST_ROOT/stdout" 2> "$TEST_ROOT/fallback.log" || fail 'manual fallback after discovery failure'
jq -e '.[4]=="25001" and .[5]=="8.8.4.4"' "$TEST_CALL" >/dev/null || fail 'manual fallback values'
TEST_IP_FAIL=0; TEST_PORT_FAIL=0
pass 'public IP/random-port failure keeps manual input available'

rm -f "$TEST_CALL"
printf '3\n:q\n' > "$TEST_ROOT/input"
if xm_menu_add < "$TEST_ROOT/input" > /dev/null 2> "$TEST_ROOT/cancel.log"; then fail 'cancel unexpectedly succeeded'; fi
[[ ! -e $TEST_CALL ]] || fail 'cancel dispatched mutation'
TEST_READY_FAIL=1
if xm_menu_add < /dev/null > /dev/null 2> "$TEST_ROOT/uninstalled.log"; then fail 'uninstalled add accepted'; fi
if xm_menu_upgrade < /dev/null > /dev/null 2> "$TEST_ROOT/uninstalled.log"; then fail 'uninstalled upgrade accepted'; fi
TEST_READY_FAIL=0
pass 'cancel and missing installation cannot dispatch mutation'

# Terminal controls are rejected before printing user input back to the terminal.
printf '\033[31m\nvalid\n' > "$TEST_ROOT/input"
xm_read TEST_VALUE 'test' < "$TEST_ROOT/input" 2> "$TEST_ROOT/control.log" || fail 'control retry'
[[ $TEST_VALUE == valid ]] || fail 'terminal control accepted'
if LC_ALL=C grep -q $'\033' "$TEST_ROOT/control.log"; then fail 'input control rendered'; fi
pass 'terminal escape input is rejected without ANSI injection'

printf '3\nyes\n' > "$TEST_ROOT/input"
xm_menu_upgrade < "$TEST_ROOT/input" > /dev/null 2> "$TEST_ROOT/upgrade.log" || fail 'preview choice'
jq -e '.[0]=="upgrade" and .[1]=="v26.10.3"' "$TEST_CALL" >/dev/null || fail 'preview choice dispatched wrong version'
[[ $(grep -c '发布：' "$TEST_ROOT/upgrade.log") == 4 ]] || fail 'four release timestamps not shown'
grep -q '预览版' "$TEST_ROOT/upgrade.log" && grep -q '正式版' "$TEST_ROOT/upgrade.log" || fail 'release channels missing'
rm -f "$TEST_CALL"
export XM_YES=1
printf '1\n\n' > "$TEST_ROOT/input"
if xm_menu_upgrade < "$TEST_ROOT/input" > /dev/null 2> "$TEST_ROOT/decline.log"; then fail 'upgrade Enter confirmation accepted'; fi
[[ ! -e $TEST_CALL ]] || fail 'upgrade without second confirmation dispatched'
export XM_YES=0
TEST_RELEASE_FAIL=1
printf 'm\ninvalid\nv26.8.1\nyes\n' > "$TEST_ROOT/input"
xm_menu_upgrade < "$TEST_ROOT/input" > /dev/null 2> "$TEST_ROOT/manual.log" || fail 'release failure/manual fallback'
jq -e '.[0]=="upgrade" and .[1]=="v26.8.1"' "$TEST_CALL" >/dev/null || fail 'manual version not dispatched'
printf '0\n' > "$TEST_ROOT/input"
xm_menu_upgrade < "$TEST_ROOT/input" > /dev/null 2> "$TEST_ROOT/return.log" || fail 'release failure return'
if xm_menu_upgrade < /dev/null > /dev/null 2> "$TEST_ROOT/eof.log"; then fail 'upgrade EOF unexpectedly succeeded'; fi
TEST_RELEASE_FAIL=0
pass 'four releases/dates, explicit second confirmation, manual fallback, return and EOF'

xm_ui_init
COLUMNS=80 xm_menu_render 2> "$TEST_ROOT/wide.log"
COLUMNS=40 xm_menu_render 2> "$TEST_ROOT/narrow.log"
[[ $(wc -l < "$TEST_ROOT/wide.log") -le 40 ]] || fail 'wide menu exceeds 40 lines'
grep -q '\[1\].*\[2\]' "$TEST_ROOT/wide.log" || fail 'wide menu not two columns'
if grep -q '\[1\].*\[2\]' "$TEST_ROOT/narrow.log"; then fail 'narrow menu still two columns'; fi
if LC_ALL=C grep -q $'\033' "$TEST_ROOT/wide.log"; then fail 'non-TTY contains ANSI'; fi
pass 'wide menu fits 40 lines, narrow menu uses one column, non-TTY output is plain'

[[ $(wc -l < "$TEST_ROOT/narrow.log") -le 40 ]] || fail 'narrow menu exceeds 40 lines'
python3 - "$TEST_ROOT/wide.log" <<'PYCOLUMNS'
import sys
lines=open(sys.argv[1]).read().splitlines()
positions=[]
for right in (2,4,7,9,11,14):
    matches=[line.index('[%s]'%right) for line in lines if '[%s]'%right in line]
    assert len(matches)==1
    positions.extend(matches)
assert len(set(positions))==1,positions
PYCOLUMNS
[[ $? == 0 ]] || fail 'wide menu second column alignment'
python3 - "$TEST_ROOT/wide.log" "$TEST_ROOT/narrow.log" <<'PYMENU'
import re,sys
expected=['安装核心','版本升级','核心回退','脚本更新','系统更新','节点管理','添加节点','删除节点','分享链接','服务操作','查看日志','运行诊断','导出配置','导入配置','完全卸载']
for path in sys.argv[1:]:
    menu=open(path).read()
    entries={int(num):label for num,label in re.findall(r'\[(\d+)\]\s+([^\s\[]+)',menu)}
    assert [entries.get(i) for i in range(1,16)]==expected,(path,entries)
    assert entries.get(0)=='退出脚本',(path,entries)
PYMENU
[[ $? == 0 ]] || fail 'wide/narrow main menu numbers and labels'
(
    platform_system_info() { printf 'Host\t'; printf '长%.0s' {1..80}; printf '\033[31m\n'; }
    COLUMNS=32 xm_menu_render 2> "$TEST_ROOT/truncated.log"
    python3 - "$TEST_ROOT/truncated.log" <<'PYTRUNCATE'
import sys,unicodedata
line=next(s for s in open(sys.argv[1]).read().splitlines() if 'Host' in s)
assert '\x1b' not in line
width=sum(0 if unicodedata.combining(c) else 2 if unicodedata.east_asian_width(c) in ('W','F') else 1 for c in line)
assert width<=32 and '…' in line,(width,line)
PYTRUNCATE
    [[ $? == 0 ]] || fail 'system info long/control display'
) || fail 'system info truncate fixture'
pass 'main menu height, aligned numbered columns and Unicode system info width are bounded'


# Real PTYs verify the TTY gate, NO_COLOR presence, and TERM=dumb behavior.
python3 - "$TEST_REPO" <<'PY'
import errno,fcntl,os,pty,struct,subprocess,sys,termios
repo=sys.argv[1]
for mode,expected,width in [('color',True,40),('no_color',False,40),('dumb',False,40),('explicit_columns',True,80),('invalid_columns',True,40),('zero_size',True,80)]:
    master,slave=pty.openpty(); env=dict(os.environ); env['TERM']='xterm-256color'; env.pop('NO_COLOR',None); env.pop('COLUMNS',None)
    fcntl.ioctl(slave,termios.TIOCSWINSZ,struct.pack('HHHH',24,0 if mode=='zero_size' else 40,0,0))
    if mode=='explicit_columns':env['COLUMNS']='80'
    if mode=='invalid_columns':env['COLUMNS']='invalid'
    if mode=='no_color':env['NO_COLOR']=''
    if mode=='dumb':env['TERM']='dumb'
    child=subprocess.Popen(['bash','-c','source "$1/lib/common.sh"; xm_ui_init; xm_ui_heading "Heading"; printf "WIDTH=%s\\n" "$(xm_terminal_width)" >&2','--',repo],stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=slave,env=env)
    os.close(slave); data=b''
    while True:
        try:
            block=os.read(master,4096)
            if not block:break
            data+=block
        except OSError as error:
            if error.errno==errno.EIO:break
            raise
    os.close(master)
    assert child.wait()==0
    assert (b'\x1b[' in data)==expected, (mode,data)
    assert ('WIDTH=%s'%width).encode() in data, (mode,data)
print('PASS real PTY colors, NO_COLOR="", TERM=dumb, stty width, COLUMNS precedence/fallback')
PY
[[ $? == 0 ]] || fail 'PTY style checks'
# Selection menus display every node and act by stable ID rather than array index.
TEST_NODE_A=$(protocol_new shadowsocks first 'First SS' 26001 8.8.8.8) || fail 'fixture A'
TEST_NODE_B=$(protocol_new shadowsocks second 'Second SS' 26002 8.8.4.4) || fail 'fixture B'
jq --argjson a "$TEST_NODE_A" --argjson b "$TEST_NODE_B" '.nodes=[$a,$b]' "$XM_STATE" > "$TEST_ROOT/state.new"
mv "$TEST_ROOT/state.new" "$XM_STATE"
printf '9\n2\n' > "$TEST_ROOT/input"
xm_menu_node share < "$TEST_ROOT/input" > "$TEST_ROOT/stdout" 2> "$TEST_ROOT/select.log" || fail 'share numbered selection'
jq -e '.[0]=="share" and .[1]=="second"' "$TEST_CALL" >/dev/null || fail 'share selection wrong ID'
grep -q '\[1\].*ss2022' "$TEST_ROOT/select.log" && grep -q '请输入 1..2' "$TEST_ROOT/select.log" || fail 'selection list/type/retry missing'
printf '1\n0\n' > "$TEST_ROOT/input"
xm_menu_node view < "$TEST_ROOT/input" > "$TEST_ROOT/view.json" 2> "$TEST_ROOT/view.log" || fail 'view numbered selection'
grep -Eq 'ID +first' "$TEST_ROOT/view.log" || fail 'view wrong node'
if grep -Fq "$(jq -r .password <<< "$TEST_NODE_A")" "$TEST_ROOT/view.log" "$TEST_ROOT/view.json"; then fail 'view leaked secret'; fi
printf '2\n' > "$TEST_ROOT/input"
xm_menu_node delete < "$TEST_ROOT/input" > /dev/null 2> "$TEST_ROOT/delete.log" || fail 'delete numbered selection'
jq -e '.[0]=="delete" and .[1]=="second"' "$TEST_CALL" >/dev/null || fail 'delete selection wrong ID'
rm -f "$TEST_CALL"
printf '0\n' > "$TEST_ROOT/input"
xm_menu_node share < "$TEST_ROOT/input" > /dev/null 2> /dev/null || fail 'selection return'
[[ ! -e $TEST_CALL ]] || fail 'return dispatched selection'
if xm_menu_node share < /dev/null > /dev/null 2> /dev/null; then fail 'selection EOF accepted'; fi
# Inject a concurrent edit precisely when selection attempts its under-lock recheck.
TEST_READY_COUNT=0
xm_ready() {
    TEST_READY_COUNT=$((TEST_READY_COUNT+1))
    if ((TEST_READY_COUNT == 2)); then
        jq '.nodes[0].name="Changed"' "$XM_STATE" > "$TEST_ROOT/concurrent"
        mv "$TEST_ROOT/concurrent" "$XM_STATE"
    fi
    return 0
}
printf '1\n' > "$TEST_ROOT/input"
if xm_menu_node share < "$TEST_ROOT/input" > /dev/null 2> "$TEST_ROOT/stale.log"; then fail 'stale node selected'; fi
[[ ! -e $TEST_CALL ]] || fail 'stale selection dispatched mutation'
grep -q '已变化' "$TEST_ROOT/stale.log" || fail 'stale selection missing feedback'
xm_ready() { [[ $TEST_READY_FAIL == 0 ]]; }
state_empty v26.3.27 > "$XM_STATE"
pass 'numbered view/share/delete select stable IDs, hide view secrets and reject stale snapshots/EOF'

for TEST_REPLY in y Y yes YES YeS; do xm_yes "$TEST_REPLY" || fail 'confirmation case rejected'; done
for TEST_REPLY in '' n no true 'yes '; do if xm_yes "$TEST_REPLY"; then fail 'invalid confirmation accepted'; fi; done
pass 'y/yes confirmation accepts any case and rejects other values'

printf '2\n\n\n\n\n\n\n\n\n\n\n' > "$TEST_ROOT/input"
xm_menu_add < "$TEST_ROOT/input" > /dev/null 2> "$TEST_ROOT/xhttp.log" || fail 'XHTTP default interaction'
jq -e '.[1]=="vless-xhttp" and (.[8]|test("^/[0-9a-f]{16}$")) and .[9]=="packet-up"' "$TEST_CALL" >/dev/null || fail 'XHTTP draft arguments'
mapfile -t TEST_ARGS < <(jq -r '.[]' "$TEST_CALL")
protocol_new "${TEST_ARGS[@]:1}" > "$TEST_ROOT/xhttp.json" || fail 'XHTTP draft invalid'
if grep -q 'Trojan TLS' "$TEST_ROOT/xhttp.log"; then fail 'Trojan still offered for new nodes'; fi
TEST_FIRST_XHTTP=$(cat "$TEST_ROOT/xhttp.json")
printf '2\n\n\n\n\n\n\n\n\n\n\n' > "$TEST_ROOT/input"
xm_menu_add < "$TEST_ROOT/input" > /dev/null 2> /dev/null || fail 'second XHTTP interaction'
mapfile -t TEST_ARGS < <(jq -r '.[]' "$TEST_CALL")
TEST_SECOND_XHTTP=$(protocol_new "${TEST_ARGS[@]:1}") || fail 'second XHTTP node'
[[ $(jq -r .id <<< "$TEST_FIRST_XHTTP") != "$(jq -r .id <<< "$TEST_SECOND_XHTTP")" && $(jq -r .path <<< "$TEST_FIRST_XHTTP") != "$(jq -r .path <<< "$TEST_SECOND_XHTTP")" && $(jq -r .uuid <<< "$TEST_FIRST_XHTTP") != "$(jq -r .uuid <<< "$TEST_SECOND_XHTTP")" ]] || fail 'random defaults repeat'
jq --argjson node "$TEST_FIRST_XHTTP" '.nodes=[$node]' "$XM_STATE" > "$TEST_ROOT/state.new"; mv "$TEST_ROOT/state.new" "$XM_STATE"
if xm_node_unique_secrets "$TEST_FIRST_XHTTP" >/dev/null 2>&1; then fail 'colliding credentials/path accepted'; fi
xm_node_unique_secrets "$TEST_SECOND_XHTTP" || fail 'independent random keys rejected'
state_empty v26.3.27 > "$XM_STATE"
pass 'XHTTP REALITY defaults validate, change per request and reject reused path/credentials'

# Set two advanced fields interactively, retry invalid data and clear one.
options=$(printf '1\nbad host\ncdn.example.com\n2\n300-100\n100-300\n3\nfalse\n2\n-\n0\n' |
    xm_menu_xhttp_options '{}') || fail 'advanced XHTTP prompts'
jq -e '.=={host:"cdn.example.com",noGRPCHeader:false}' <<< "$options" >/dev/null || fail 'XHTTP field selection lost data'
pass 'XHTTP field selection validates, retries and resets individual values'

# New-node defaults must reach the dispatcher and real protocol validation,
# while an existing node and its edit defaults retain the user's chosen SNI.
for TEST_PROTOCOL_CHOICE in 1 2; do
    printf '%s\n\n\n\n\n\n\n\n\n\n' "$TEST_PROTOCOL_CHOICE" > "$TEST_ROOT/input"
    xm_menu_add < "$TEST_ROOT/input" >/dev/null 2> "$TEST_ROOT/default-sni.log" || fail 'default SNI interaction'
    jq -e '.[6]=="genshin.hoyoverse.com" and .[7]=="genshin.hoyoverse.com:443"' "$TEST_CALL" >/dev/null || fail 'default SNI or target differs'
    grep -Fq '[genshin.hoyoverse.com]' "$TEST_ROOT/default-sni.log" || fail 'default SNI prompt differs'
    mapfile -t TEST_ARGS < <(jq -r '.[]' "$TEST_CALL")
    TEST_DEFAULT_SNI_NODE=$(protocol_new "${TEST_ARGS[@]:1}") || fail 'default SNI node invalid'
    jq -e '.sni=="genshin.hoyoverse.com" and .target=="genshin.hoyoverse.com:443"' <<< "$TEST_DEFAULT_SNI_NODE" >/dev/null || fail 'validated default SNI differs'
    TEST_EXISTING_SNI_NODE=$(jq -c '.sni="www.example.com" | .target="www.example.com:443" | .port=26003' <<< "$TEST_DEFAULT_SNI_NODE")
    jq --argjson node "$TEST_EXISTING_SNI_NODE" '.nodes=[$node]' "$XM_STATE" > "$TEST_ROOT/state.new"
    mv "$TEST_ROOT/state.new" "$XM_STATE"
    cp "$XM_STATE" "$TEST_ROOT/existing-sni-state"
    rm -f "$TEST_CALL"
    printf '\n' > "$TEST_ROOT/input"
    xm_menu_edit "$TEST_EXISTING_SNI_NODE" sni < "$TEST_ROOT/input" >/dev/null 2> "$TEST_ROOT/existing-sni.log" || fail 'existing SNI Enter interaction'
    [[ ! -e $TEST_CALL ]] || fail 'existing SNI Enter dispatched a mutation'
    grep -Fq '[www.example.com]' "$TEST_ROOT/existing-sni.log" || fail 'existing SNI edit replaced current default'
    cmp -s "$XM_STATE" "$TEST_ROOT/existing-sni-state" || fail 'existing SNI state changed'
    state_empty v26.3.27 > "$XM_STATE"
done
pass 'REALITY and XHTTP default to genshin.hoyoverse.com:443, while existing SNI and edit Enter are preserved'

# One SNI prompt automatically selects and validates the target for both types.
for TEST_PROTOCOL_CHOICE in 1 2; do
    printf '%s\n\n\n\n8.8.4.4\nwww.example.com\n\n\n\n\n' "$TEST_PROTOCOL_CHOICE" > "$TEST_ROOT/input"
    xm_menu_add < "$TEST_ROOT/input" >/dev/null 2> "$TEST_ROOT/sni-once.log" || fail 'single SNI interaction'
    jq -e '.[6]=="www.example.com" and .[7]=="www.example.com:443"' "$TEST_CALL" >/dev/null || fail 'automatic target differs from SNI'
    [[ $(grep -o 'REALITY SNI（域名/IPv4）' "$TEST_ROOT/sni-once.log" | wc -l) == 1 ]] || fail 'SNI prompted more than once'
    if grep -q 'REALITY 目标（域名:端口）' "$TEST_ROOT/sni-once.log"; then fail 'target prompted separately'; fi
    grep -q '更多配置' "$TEST_ROOT/sni-once.log" || fail 'automatic target explanation missing'
    mapfile -t TEST_ARGS < <(jq -r '.[]' "$TEST_CALL")
    protocol_new "${TEST_ARGS[@]:1}" >/dev/null || fail 'single SNI node invalid'
done
pass 'REALITY and XHTTP ask SNI once, use SNI:443 and validate the resulting node'


# Use the real dispatcher/schedule functions, replacing only platform effects.
# shellcheck disable=SC1090
source <(sed -n '/^xm_dispatch() {/,/^}/p' "$TEST_REPO/xray-manager.sh")
(
    TEST_UPDATE_CALL="$TEST_ROOT/system-update-call"
    TEST_ALLOW_ROOT=1 TEST_OS=debian TEST_PLATFORM_STATUS=0
    xm_require_root() { [[ $TEST_ALLOW_ROOT == 1 ]]; }
    platform_detect() {
        [[ $TEST_OS != invalid ]] || return 1
        XM_OS=$TEST_OS
        # Sourced xm_update_system reads this value; ShellCheck cannot follow the test fixture.
        # shellcheck disable=SC2034
        XM_OS_VERSION=13
    }
    platform_system_update() { printf '%s\n' "$XM_OS" >> "$TEST_UPDATE_CALL"; return "$TEST_PLATFORM_STATUS"; }
    if xm_dispatch update-system extra >/dev/null 2>&1; then fail 'system update accepted argument'; else [[ $? == 2 ]] || fail 'system update argument status'; fi
    [[ ! -e $TEST_UPDATE_CALL ]] || fail 'invalid argument reached system updater'
    if xm_main --yes update-system >/dev/null 2>&1; then fail 'XM_ROOT system update permitted'; fi
    [[ ! -e $TEST_UPDATE_CALL ]] || fail 'sandbox reached system updater'
    XM_ROOT=
    XM_ETC="$TEST_ROOT/no-install-etc"
    TEST_ALLOW_ROOT=0
    if xm_main --yes update-system >/dev/null 2>&1; then fail 'non-root system update permitted'; fi
    [[ ! -e $TEST_UPDATE_CALL ]] || fail 'root check reached system updater'
    TEST_ALLOW_ROOT=1 TEST_OS=invalid
    if xm_main --yes update-system >/dev/null 2>&1; then fail 'unsupported OS system update permitted'; fi
    [[ ! -e $TEST_UPDATE_CALL ]] || fail 'OS check reached system updater'
    TEST_OS=debian XM_YES=0
    if xm_dispatch update-system </dev/null >/dev/null 2> "$TEST_ROOT/system-no-confirm.log"; then fail 'noninteractive update without --yes permitted'; else [[ $? == 2 ]] || fail 'noninteractive confirmation status'; fi
    [[ ! -e $TEST_UPDATE_CALL ]] || fail 'missing confirmation reached system updater'
    xm_confirm() { local answer; [[ $XM_YES == 1 ]] && return 0; IFS= read -r answer || return 2; xm_yes "$answer" || return 2; }
    printf 'n\n' > "$TEST_ROOT/input"
    if xm_dispatch update-system < "$TEST_ROOT/input" >/dev/null 2>&1; then fail 'declined system update permitted'; else [[ $? == 2 ]] || fail 'declined system update status'; fi
    [[ ! -e $TEST_UPDATE_CALL ]] || fail 'decline reached system updater'
    printf 'YeS\n' > "$TEST_ROOT/input"
    xm_dispatch update-system < "$TEST_ROOT/input" >/dev/null 2> "$TEST_ROOT/system-debian.log" || fail 'confirmed Debian system update'
    [[ $(cat "$TEST_UPDATE_CALL") == debian ]] || fail 'Debian update not dispatched exactly once'
    grep -Fq 'apt-get --error-on=any update && DEBIAN_FRONTEND=noninteractive apt-get upgrade --with-new-pkgs -y' "$TEST_ROOT/system-debian.log" || fail 'Debian command not shown before confirmation'
    grep -Fq '无法通用回滚' "$TEST_ROOT/system-debian.log" || fail 'system update consequence missing'
    TEST_OS=alpine
    xm_main --yes update-system >/dev/null 2> "$TEST_ROOT/system-alpine.log" || fail 'Alpine --yes system update'
    [[ $(cat "$TEST_UPDATE_CALL") == $'debian\nalpine' ]] || fail 'Alpine update not dispatched exactly once'
    grep -Fq 'apk update && apk upgrade' "$TEST_ROOT/system-alpine.log" || fail 'Alpine command not shown'
    TEST_PLATFORM_STATUS=23
    if xm_main --yes update-system >/dev/null 2>&1; then fail 'platform failure hidden'; else [[ $? == 23 ]] || fail 'platform failure code lost'; fi
    TEST_PLATFORM_STATUS=0
    XM_ETC="$TEST_ROOT/root/etc/xray-manager"
    printf 'xray-manager:1\n' > "$XM_ETC/.xray-manager-owned"
    TEST_BEFORE=$(wc -l < "$TEST_UPDATE_CALL")
    exec {TEST_HELD_FD}>"$XM_ETC/.manager.lock"
    flock -n "$TEST_HELD_FD" || fail 'lock contention fixture'
    if xm_main --yes update-system >/dev/null 2>&1; then fail 'busy manager lock allowed manual package update'; fi
    [[ $(wc -l < "$TEST_UPDATE_CALL") == "$TEST_BEFORE" ]] || fail 'busy lock reached package updater'
    exec {TEST_HELD_FD}>&-
    xm_main --yes update-system >/dev/null 2>&1 || fail 'installed manual update after lock acquisition'
    [[ -z $XM_LOCK_FD && $(wc -l < "$TEST_UPDATE_CALL") -eq $((TEST_BEFORE+1)) ]] || fail 'installed update skipped lock or platform'
) || fail 'system update CLI safety fixture'
pass 'system update CLI rejects sandbox/root/OS/arguments, requires confirmation and the manager lock, and propagates failure'
(
    TEST_SCHEDULE_CALL="$TEST_ROOT/system-schedule-call"
    TEST_SCHEDULE_ENABLED=0 TEST_SCHEDULE_FAIL=0 TEST_SYSTEM_CALL="$TEST_ROOT/scheduled-system-call"
    TEST_DUE_RESULT=due TEST_DUE_FAILURE=0 TEST_DUE_CALL="$TEST_ROOT/system-schedule-due-call"
    xm_require_root() { return 0; }
    platform_detect() { return 0; }
    xm_ready() { return 0; }
    platform_system_update_schedule() {
        if [[ $1 == status ]]; then
            if [[ $TEST_SCHEDULE_ENABLED == 1 ]]; then printf 'enabled\tweekly\t04:00\tUTC\t2026-10-12 04:00\n'; else printf 'disabled\tmanual\t-\tUTC\t-\n'; fi
            return 0
        fi
        printf '%s\n' "$*" >> "$TEST_SCHEDULE_CALL"
        [[ $TEST_SCHEDULE_FAIL == 0 ]]
    }
    platform_system_update_schedule_due() {
        printf '%s\n' "$*" >> "$TEST_DUE_CALL"
        [[ $TEST_DUE_FAILURE == 0 ]] || return 1
        printf '%s\n' "$TEST_DUE_RESULT"
    }
    platform_system_update() { printf 'update\n' >> "$TEST_SYSTEM_CALL"; return 0; }
    xm_confirm() { local answer; [[ $XM_YES == 1 ]] && return 0; IFS= read -r answer || return 2; xm_yes "$answer" || return 2; }
    if xm_dispatch system-update-schedule set yearly 04:00 >/dev/null 2>&1; then fail 'invalid system update period accepted'; else [[ $? == 2 ]] || fail 'invalid system update period status'; fi
    if xm_dispatch system-update-schedule set daily 4:00 >/dev/null 2>&1; then fail 'invalid system update time accepted'; else [[ $? == 2 ]] || fail 'invalid system update time status'; fi
    [[ ! -e $TEST_SCHEDULE_CALL ]] || fail 'invalid system schedule reached platform'
    if xm_main --yes system-update-schedule set daily 04:00 >/dev/null 2>&1; then fail 'sandbox system schedule permitted'; fi
    [[ ! -e $TEST_SCHEDULE_CALL ]] || fail 'sandbox schedule reached platform'
    XM_ROOT='' XM_YES=0
    [[ $(xm_dispatch system-update-schedule status) == $'disabled\tmanual\t-\tUTC\t-' ]] || fail 'disabled system schedule status'
    if xm_dispatch scheduled-system-update >/dev/null 2>&1; then fail 'disabled scheduled worker ran'; fi
    [[ ! -e $TEST_DUE_CALL ]] || fail 'disabled worker reached due check'
    [[ ! -e $TEST_SYSTEM_CALL ]] || fail 'disabled worker reached package updater'
    printf 'n\n' > "$TEST_ROOT/input"
    if xm_dispatch system-update-schedule set daily 04:00 < "$TEST_ROOT/input" >/dev/null 2>&1; then fail 'declined system schedule enabled'; else [[ $? == 2 ]] || fail 'declined system schedule status'; fi
    [[ ! -e $TEST_SCHEDULE_CALL ]] || fail 'declined schedule reached platform'
    TEST_SCHEDULE_FAIL=1
    if xm_main --yes system-update-schedule set daily 04:00 >/dev/null 2>&1; then fail 'platform schedule failure hidden'; fi
    TEST_SCHEDULE_FAIL=0
    XM_YES=0
    : > "$TEST_SCHEDULE_CALL"
    printf 'YeS\n' > "$TEST_ROOT/input"
    xm_dispatch system-update-schedule set weekly 04:00 < "$TEST_ROOT/input" >/dev/null 2>&1 || fail 'confirmed weekly system schedule'
    [[ $(cat "$TEST_SCHEDULE_CALL") == 'set weekly 04:00' ]] || fail 'weekly schedule arguments'
    TEST_SCHEDULE_ENABLED=1
    TEST_DUE_RESULT=not-due
    xm_dispatch scheduled-system-update >/dev/null 2>&1 || fail 'late scheduled worker did not skip cleanly'
    [[ ! -e $TEST_SYSTEM_CALL ]] || fail 'late scheduled worker reached package updater'
    TEST_DUE_RESULT=invalid
    if xm_dispatch scheduled-system-update >/dev/null 2>&1; then fail 'invalid due response accepted'; fi
    [[ ! -e $TEST_SYSTEM_CALL ]] || fail 'invalid due response reached package updater'
    TEST_DUE_RESULT=due TEST_DUE_FAILURE=1
    if xm_dispatch scheduled-system-update >/dev/null 2>&1; then fail 'due calculation failure accepted'; fi
    [[ ! -e $TEST_SYSTEM_CALL ]] || fail 'due calculation failure reached package updater'
    TEST_DUE_FAILURE=0
    xm_dispatch scheduled-system-update >/dev/null 2>&1 || fail 'enabled scheduled worker'
    [[ $(cat "$TEST_DUE_CALL") == $'weekly 04:00\nweekly 04:00\nweekly 04:00\nweekly 04:00' ]] || fail 'scheduled worker due arguments'
    [[ $(cat "$TEST_SYSTEM_CALL") == update ]] || fail 'scheduled worker package dispatch'
    TEST_SCHEDULE_ENABLED=0
    printf 'n\n' > "$TEST_ROOT/input"
    if xm_dispatch system-update-schedule disable < "$TEST_ROOT/input" >/dev/null 2>&1; then fail 'declined schedule disable accepted'; fi
    [[ $(cat "$TEST_SCHEDULE_CALL") == 'set weekly 04:00' ]] || fail 'declined disable reached platform'
    xm_main --yes system-update-schedule disable >/dev/null 2>&1 || fail 'explicit disable with --yes'
    [[ $(tail -n 1 "$TEST_SCHEDULE_CALL") == disable ]] || fail 'disable schedule arguments'
) || fail 'system update schedule CLI fixture'
pass 'system update schedule validates period/time, confirms changes and gates the internal worker'
TEST_CHECK_LOCK=0
platform_restart_schedule() {
    if [[ $TEST_CHECK_LOCK == 1 && -e /proc/self/fd/$XM_LOCK_FD ]]; then fail 'scheduler platform inherited manager lock'; fi
    printf '%s\n' "$*" > "$TEST_ROOT/schedule-call"
    [[ $1 != status ]] || printf 'disabled\t-\tUTC\t-\n'
}
if [[ -d /proc/self/fd ]]; then
    exec {XM_LOCK_FD}>"$TEST_ROOT/lock-probe"
    TEST_CHECK_LOCK=1
    xm_schedule status >/dev/null || fail 'scheduler lock closure'
    [[ -e /proc/self/fd/$XM_LOCK_FD ]] || fail 'scheduler closure lost parent lock'
    TEST_CHECK_LOCK=0
    xm_unlock
    rm -f "$TEST_ROOT/schedule-call"
fi
xm_confirm() { local reply; IFS= read -r reply || return 2; xm_yes "$reply"; }
printf 'Y\n' > "$TEST_ROOT/input"
xm_dispatch schedule set 04:00 < "$TEST_ROOT/input" >/dev/null 2> /dev/null || fail 'schedule case confirmation'
[[ $(cat "$TEST_ROOT/schedule-call") == 'set 04:00' ]] || fail 'schedule arguments'
rm -f "$TEST_ROOT/schedule-call"
for TEST_TIME in 4:00 24:00 04:60 '04:00;id'; do
    if xm_dispatch schedule set "$TEST_TIME" < /dev/null >/dev/null 2>&1; then fail 'invalid schedule accepted'; fi
done
[[ ! -e $TEST_ROOT/schedule-call ]] || fail 'invalid time reached platform'
printf 'n\n' > "$TEST_ROOT/input"
if xm_dispatch schedule disable < "$TEST_ROOT/input" >/dev/null 2>&1; then fail 'schedule decline accepted'; fi
[[ ! -e $TEST_ROOT/schedule-call ]] || fail 'declined schedule reached platform'
TEST_RUNNING=0; TEST_RESTARTED=0
platform_restart_schedule_due() { return 0; }
xm_service_call() { if [[ $1 == status ]]; then [[ $TEST_RUNNING == 1 ]]; else TEST_RESTARTED=$((TEST_RESTARTED+1)); fi; }
xm_service_validate() { return 0; }
platform_health() { return 0; }
xm_dispatch scheduled-restart >/dev/null 2>&1 || fail 'stopped scheduled runner'
[[ $TEST_RESTARTED == 0 ]] || fail 'scheduled runner started stopped core'
TEST_RUNNING=1
xm_dispatch scheduled-restart >/dev/null 2>&1 || fail 'running scheduled runner'
[[ $TEST_RESTARTED == 1 ]] || fail 'scheduled runner did not restart active core'
pass 'schedule strict time, y confirmation, decline, and stopped-core skip'

# Test all main-menu routes without executing privileged mutations. The same
# public menu loop consumes actual user choices, including path prompts.
(
    xm_require_root() { return 0; }
    xm_menu_render() { return 0; }
    xm_pause() { return 0; }
    xm_menu_ready() { return 0; }
    xm_dispatch() { printf '%s\n' "$1" >> "$TEST_ROOT/routes"; return 1; }
    xm_menu_upgrade() { printf 'upgrade\n' >> "$TEST_ROOT/routes"; }
    xm_menu_node() { printf 'node-%s\n' "$1" >> "$TEST_ROOT/routes"; }
    xm_menu_add() { printf 'add\n' >> "$TEST_ROOT/routes"; }
    xm_menu_service() { printf 'service\n' >> "$TEST_ROOT/routes"; }
    xm_menu_system_update() { printf 'system-update-menu\n' >> "$TEST_ROOT/routes"; }
    xm_menu_logs() { printf 'logs\n' >> "$TEST_ROOT/routes"; }
    printf '1\n2\n3\n4\n5\n6\n7\n8\n9\n10\n11\n12\n13\n/tmp/export.json\n14\n/tmp/import.json\n15\n0\n' > "$TEST_ROOT/route-input"
    xm_menu < "$TEST_ROOT/route-input" >/dev/null 2> "$TEST_ROOT/route-log" || fail 'main menu route loop'
    printf 'install\nupgrade\nrollback\nupdate-manager\nsystem-update-menu\nnode-view\nadd\nnode-delete\nnode-share\nservice\nlogs\ndiagnose\nexport\nimport\nuninstall\n' > "$TEST_ROOT/expected-routes"
    cmp "$TEST_ROOT/routes" "$TEST_ROOT/expected-routes" || fail 'main menu numbering mismatches handlers'
) || fail 'main menu dispatch fixture'
pass 'main menu numbers 1..15 route to every intended handler'
(
    TEST_MENU_STATUS=enabled
    xm_dispatch() {
        if [[ $1 == system-update-schedule && $2 == status ]]; then printf '%s\tweekly\t04:00\tUTC\t2026-10-12 04:00\n' "$TEST_MENU_STATUS"
        else printf '%s\n' "$*" >> "$TEST_ROOT/system-menu-routes"; fi
    }
    printf '1\n' > "$TEST_ROOT/input"
    xm_menu_system_update < "$TEST_ROOT/input" >/dev/null 2> "$TEST_ROOT/system-menu.log" || fail 'immediate update submenu'
    grep -Fq '每周一 04:00' "$TEST_ROOT/system-menu.log" || fail 'schedule status not displayed'
    grep -Fq '下次执行' "$TEST_ROOT/system-menu.log" || fail 'next run not displayed'
    TEST_MENU_STATUS=disabled
    printf '0\n' > "$TEST_ROOT/input"
    xm_menu_system_update < "$TEST_ROOT/input" >/dev/null 2> "$TEST_ROOT/system-stopped.log" || fail 'stopped system schedule display'
    grep -Fq '已配置每周一 04:00，任务未运行' "$TEST_ROOT/system-stopped.log" || fail 'stopped schedule mislabelled as manual'
    grep -Fq '专属调度日志' "$TEST_ROOT/system-stopped.log" || fail 'stopped schedule recovery hint missing'
    if grep -Fq '下次执行' "$TEST_ROOT/system-stopped.log"; then fail 'stopped schedule claims next run'; fi
    TEST_MENU_STATUS=enabled
    printf '2\nbad\n05:10\n' > "$TEST_ROOT/input"
    xm_menu_system_update < "$TEST_ROOT/input" >/dev/null 2>&1 || fail 'daily submenu time retry'
    printf '3\n\n' > "$TEST_ROOT/input"
    xm_menu_system_update < "$TEST_ROOT/input" >/dev/null 2>&1 || fail 'weekly submenu default'
    printf '4\n\n' > "$TEST_ROOT/input"
    xm_menu_system_update < "$TEST_ROOT/input" >/dev/null 2>&1 || fail 'monthly submenu default'
    printf '5\n' > "$TEST_ROOT/input"
    xm_menu_system_update < "$TEST_ROOT/input" >/dev/null 2>&1 || fail 'manual-only submenu'
    printf 'update-system\nsystem-update-schedule set daily 05:10\nsystem-update-schedule set weekly 04:00\nsystem-update-schedule set monthly 04:00\nsystem-update-schedule disable\n' > "$TEST_ROOT/system-menu-expected"
    cmp "$TEST_ROOT/system-menu-routes" "$TEST_ROOT/system-menu-expected" || fail 'system update submenu routes'
) || fail 'system update submenu fixture'
pass 'system update submenu shows status and routes immediate/daily/weekly/monthly/manual choices'
# Selection keeps full data/identity while only the display copy is cropped.
xm_dispatch() { printf '%s\0' "$@" | jq -Rs 'split("\u0000")[:-1]' > "$TEST_CALL"; }
state_empty v26.3.27 > "$XM_STATE"
protocol_new shadowsocks wide-id '超长节点名称汉字宽字符测试🙂重复重复重复重复重复重复重复' 25001 2001:db8::1234 > "$TEST_ROOT/long-node" || fail 'long node fixture'
jq --slurpfile node "$TEST_ROOT/long-node" '.nodes=[$node[0]]' "$XM_STATE" > "$TEST_ROOT/long-state"
cp "$TEST_ROOT/long-state" "$XM_STATE"
for TEST_WIDTH in 40 80; do
    printf '1\n' > "$TEST_ROOT/long-input"
    COLUMNS=$TEST_WIDTH xm_menu_node share < "$TEST_ROOT/long-input" >/dev/null 2> "$TEST_ROOT/long-list" || fail 'long node selection'
    jq -e '.[0]=="share" and .[1]=="wide-id"' "$TEST_CALL" >/dev/null || fail 'display cropping changed selected identity'
    python3 - "$TEST_ROOT/long-list" "$TEST_WIDTH" <<'PYLIST'
import sys,unicodedata
lines=open(sys.argv[1]).read().splitlines(); width=int(sys.argv[2]); listing=[]
for line in lines:
    if line.startswith('[1]') or line.startswith('    ') or line.startswith('  ID '):listing.append(line)
for line in listing:
    cells=sum(0 if unicodedata.combining(c) else 2 if unicodedata.east_asian_width(c) in ('W','F') else 1 for c in line)
    assert cells<=width,(cells,line)
assert any('[1] ss2022' in line for line in listing)
assert any('[2001:db8::1234]:25001' in line for line in listing)
assert '\x1b' not in '\n'.join(listing)
PYLIST
    [[ $? == 0 ]] || fail 'long node listing width or IPv6'
    cmp "$XM_STATE" "$TEST_ROOT/long-state" || fail 'display changed actual state'
done
pass '40/80-column long-node lists preserve numbering/type/IPv6 and exact selected state'
for TEST_DISPLAY_NAME in $'\u200b' $'\u0301'; do
    jq --arg name "$TEST_DISPLAY_NAME" '.[0].name=$name' <<< "[$(cat "$TEST_ROOT/long-node")]" | xm_ui_format nodes 40 > "$TEST_ROOT/zero-width-list" || fail 'zero width display fixture'
    IFS=$'\t' read -r TEST_NUMBER TEST_KIND TEST_NAME TEST_ADDRESS TEST_ID < "$TEST_ROOT/zero-width-list"
    [[ $TEST_NUMBER == 1 && $TEST_KIND == ss2022 && $TEST_NAME == 未知 && $TEST_ADDRESS == '[2001:db8::1234]:25001' && $TEST_ID == wide-id ]] || fail 'zero-width name shifted display slots'
done
pass 'control-only and combining-only names retain visible slots and original identity'
