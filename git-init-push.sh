#!/usr/bin/env bash
# 把一个项目目录推送到 GitHub 仓库（首次上传 / 已有仓库补推远程）。
#
# 用法:
#   ./git-init-push.sh <仓库名> [选项]
#
# 选项:
#   -d, --dir <路径>        项目目录（默认：当前目录）
#   -o, --owner <账号>      GitHub 账号（默认：从 ssh -T 自动识别）
#   -m, --message <信息>    首次提交信息（默认：初始化：<仓库名>）
#   -l, --local-only        只做本地 init + commit，不绑远程、不推送
#   -n, --dry-run           只做检查并打印将执行的动作，不改动任何东西
#   -y, --yes               跳过交互确认
#   -h, --help              显示帮助
#
# 前置条件（只需做一次）:
#   1. GitHub 网页端已建好空仓库（不要勾 README / .gitignore / license）
#   2. SSH 已配置：ssh -T git@github.com 输出 Hi <账号>!
#
# 退出码: 0 成功 / 1 参数或环境错误 / 2 自检拦截（大文件、机密文件）

set -euo pipefail

REPO=""
DIR="$PWD"
OWNER=""
MESSAGE=""
LOCAL_ONLY=0
DRY_RUN=0
ASSUME_YES=0

MAX_WARN_MB=50
MAX_HARD_MB=100

usage() {
    awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
    exit 0
}

log()  { printf '%s\n' "$*"; }
step() { printf '\n[%s] %s\n' "$1" "$2"; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

# ---------- 参数解析 ----------
while [ $# -gt 0 ]; do
    case "$1" in
        -d|--dir)        DIR="${2:-}"; shift 2 ;;
        -o|--owner)      OWNER="${2:-}"; shift 2 ;;
        -m|--message)    MESSAGE="${2:-}"; shift 2 ;;
        -l|--local-only) LOCAL_ONLY=1; shift ;;
        -n|--dry-run)    DRY_RUN=1; shift ;;
        -y|--yes)        ASSUME_YES=1; shift ;;
        -h|--help)       usage ;;
        -*)              die "未知选项: $1（-h 查看帮助）" ;;
        *)
            [ -z "$REPO" ] || die "只能指定一个仓库名，多余参数: $1"
            REPO="$1"; shift ;;
    esac
done

[ -n "$REPO" ] || { printf 'ERROR: 缺少仓库名\n\n' >&2; usage; }

case "$REPO" in
    *[!A-Za-z0-9._-]*) die "仓库名只能含字母、数字、点、下划线、连字符: $REPO" ;;
esac

MESSAGE="${MESSAGE:-初始化：$REPO}"

# ---------- 步骤 1：环境检查 ----------
step 1/8 "环境检查"

command -v git >/dev/null || die "找不到 git"
log "git      : $(git --version)"

[ -d "$DIR" ] || die "目录不存在: $DIR"
DIR="$(cd "$DIR" && pwd)"

case "$DIR" in
    "$HOME"|"/"|"/c"|"/c/Users") die "拒绝在 $DIR 初始化仓库，请指定具体项目目录（-d）" ;;
esac
log "项目目录 : $DIR"
log "仓库名   : $REPO"

cd "$DIR"

# ---------- 步骤 2：初始化 git ----------
step 2/8 "初始化 git 仓库"

if [ -d .git ]; then
    CUR_BRANCH="$(git symbolic-ref --short HEAD 2>/dev/null || echo '(无提交)')"
    log "已存在 .git，跳过 init（当前分支: $CUR_BRANCH）"
else
    if [ "$DRY_RUN" -eq 1 ]; then
        log "[dry-run] git init -b main"
    else
        git init -b main >/dev/null
        log "已创建 .git，默认分支 main"
    fi
fi

if [ -d .git ] && [ "$DRY_RUN" -eq 0 ]; then
    if git show-ref --verify --quiet refs/heads/master && ! git show-ref --verify --quiet refs/heads/main; then
        git branch -M main
        log "分支 master → main"
    fi
fi

# ---------- 步骤 3：.gitignore ----------
step 3/8 ".gitignore"

if [ -f .gitignore ]; then
    log "已存在 .gitignore，保持不变（$(wc -l < .gitignore) 行）"
elif [ "$DRY_RUN" -eq 1 ]; then
    log "[dry-run] 将写入默认 .gitignore"
else
    cat > .gitignore <<'EOF'
# 构建产物
build/
build-*/
out/
dist/*.exe
*.o
*.obj
*.a
*.so
*.dll
*.exe

# 依赖目录
node_modules/
__pycache__/
*.pyc
.venv/
venv/

# 编辑器与系统
.vscode/
.idea/
*.swp
Thumbs.db
desktop.ini

# 大体积媒体与测试产物
*.mp4
*.mkv
*.bmp
*.iso

# 机密（务必不要入库）
.env
.env.*
*.key
*.pem
*.pfx
id_rsa*
id_ed25519*
credentials*
secrets*
EOF
    log "已写入默认 .gitignore"
fi

# ---------- 步骤 4：暂存 + 自检 ----------
step 4/8 "暂存与自检"

if [ "$DRY_RUN" -eq 0 ]; then
    git add -A 2>/dev/null || git add -A
fi

# 干跑且尚未 init 时没有索引，用文件系统快照代替 git 查询
if git rev-parse --git-dir >/dev/null 2>&1; then
    FILES="$(git diff --cached --name-only)"
else
    FILES="$(find . -type f -not -path './.git/*' | sed 's|^\./||')"
fi

FILE_COUNT="$(printf '%s' "$FILES" | grep -c . || true)"
log "待提交文件: $FILE_COUNT 个"

BIG="$(printf '%s\n' "$FILES" | grep -v '^$' | tr '\n' '\0' \
        | xargs -0 -r du -k 2>/dev/null \
        | awk -v w=$((MAX_WARN_MB*1024)) -v h=$((MAX_HARD_MB*1024)) \
          '$1>w { printf "%s KB\t%s\t%s\n", $1, $2, ($1>h ? "HARD" : "WARN") }' || true)"
if [ -n "$BIG" ]; then
    log "发现大文件（>${MAX_WARN_MB}MB 警告，>${MAX_HARD_MB}MB GitHub 拒收）:"
    printf '%s\n' "$BIG"
    if printf '%s\n' "$BIG" | grep -q HARD; then
        die "存在超过 ${MAX_HARD_MB}MB 的文件，请移出仓库或改用 git lfs"
    fi
else
    log "大文件检查: 通过"
fi

SECRETS="$(printf '%s\n' "$FILES" \
    | grep -Ei '(^|/)\.env($|\.)|\.(key|pem|pfx|p12)$|(^|/)id_(rsa|ed25519)|(^|/)credentials|(^|/)secrets' || true)"
if [ -n "$SECRETS" ]; then
    log "警告：疑似机密文件被暂存:"
    printf '%s\n' "$SECRETS" | sed 's/^/  /'
    if [ "$ASSUME_YES" -eq 0 ] && [ "$DRY_RUN" -eq 0 ]; then
        printf '继续提交? [y/N] '
        read -r ans
        case "$ans" in y|Y|yes|YES) ;; *) die "已中止（先 git rm --cached 这些文件）" ;; esac
    fi
else
    log "机密文件检查: 通过"
fi

# ---------- 步骤 5：提交身份 ----------
step 5/8 "提交身份"

GIT_EMAIL="$(git config user.email || true)"
GIT_NAME="$(git config user.name || true)"

if [ -z "$GIT_EMAIL" ] || [ -z "$GIT_NAME" ]; then
    if [ "$LOCAL_ONLY" -eq 1 ] || [ "$DRY_RUN" -eq 1 ]; then
        log "未配置 user.name / user.email（提交会失败）"
        log "请先执行: git config --global user.name \"你的名字\" && git config --global user.email \"你的GitHub邮箱\""
        [ "$DRY_RUN" -eq 1 ] || die "缺少提交身份"
    else
        if [ -z "$OWNER" ]; then
            SSH_OUT="$(ssh -o BatchMode=yes -o ConnectTimeout=10 -T git@github.com 2>&1 || true)"
            printf '%s' "$SSH_OUT" | grep -q 'successfully authenticated' \
                || die "SSH 认证失败，先跑 ssh -T git@github.com 排错（见同目录 04_GitHub_SSH_配置与排错.md）"
            OWNER="$(printf '%s' "$SSH_OUT" | sed -n 's/^Hi \([^!]*\)!.*/\1/p')"
        fi
        git config user.name "$OWNER"
        git config user.email "${OWNER}@users.noreply.github.com"
        log "未配置全局身份，已写入仓库级身份: $OWNER <${OWNER}@users.noreply.github.com>"
    fi
else
    log "已配置: $GIT_NAME <$GIT_EMAIL>"
fi

# ---------- 步骤 6：提交 ----------
step 6/8 "提交"

if [ "$FILE_COUNT" -eq 0 ] && git rev-parse --verify HEAD >/dev/null 2>&1; then
    log "没有新变更，跳过 commit"
elif [ "$DRY_RUN" -eq 1 ]; then
    log "[dry-run] git commit -m \"$MESSAGE\""
else
    git commit -q -m "$MESSAGE"
    log "已提交: $(git log --oneline -1)"
fi

# ---------- 步骤 7：绑定远程 ----------
step 7/8 "绑定远程"

if [ "$LOCAL_ONLY" -eq 1 ]; then
    log "--local-only：跳过远程绑定与推送"
    log "后续手动执行: git remote add origin git@github.com:<账号>/$REPO.git && git push -u origin main"
    exit 0
fi

if [ -z "$OWNER" ]; then
    SSH_OUT="$(ssh -o BatchMode=yes -o ConnectTimeout=10 -T git@github.com 2>&1 || true)"
    printf '%s' "$SSH_OUT" | grep -q 'successfully authenticated' \
        || die "SSH 认证失败，先跑 ssh -T git@github.com 排错（见同目录 04_GitHub_SSH_配置与排错.md）"
    OWNER="$(printf '%s' "$SSH_OUT" | sed -n 's/^Hi \([^!]*\)!.*/\1/p')"
    log "SSH 认证: $OWNER"
fi

REMOTE_URL="git@github.com:${OWNER}/${REPO}.git"
log "远程地址 : $REMOTE_URL"

if git remote get-url origin >/dev/null 2>&1; then
    CUR_URL="$(git remote get-url origin)"
    if [ "$CUR_URL" = "$REMOTE_URL" ]; then
        log "origin 已指向目标地址，跳过"
    else
        log "origin 当前为 $CUR_URL"
        if [ "$DRY_RUN" -eq 1 ]; then
            log "[dry-run] git remote set-url origin $REMOTE_URL"
        else
            if [ "$ASSUME_YES" -eq 0 ]; then
                printf '改写 origin? [y/N] '
                read -r ans
                case "$ans" in y|Y|yes|YES) ;; *) die "已中止" ;; esac
            fi
            git remote set-url origin "$REMOTE_URL"
            log "已改写 origin"
        fi
    fi
elif [ "$DRY_RUN" -eq 1 ]; then
    log "[dry-run] git remote add origin $REMOTE_URL"
else
    git remote add origin "$REMOTE_URL"
    log "已添加 origin"
fi

# ---------- 步骤 8：推送 + 验证 ----------
step 8/8 "推送与验证"

if [ "$DRY_RUN" -eq 1 ]; then
    log "[dry-run] git push -u origin main"
    log "[dry-run] git ls-remote origin"
    log "dry-run 结束，未改动任何东西"
    exit 0
fi

if ! git push -u origin main; then
    printf '\n推送失败。常见原因:\n' >&2
    printf '  - 网页端建库时勾了 README: git pull --rebase origin main 后重试\n' >&2
    printf '  - 仓库名写错或尚未创建: 到 GitHub 网页确认\n' >&2
    printf '  - 权限/密钥问题: ssh -T git@github.com 复测\n' >&2
    exit 1
fi

LOCAL_HEAD="$(git rev-parse HEAD)"
REMOTE_HEAD="$(git ls-remote origin refs/heads/main | cut -f1)"
if [ "$LOCAL_HEAD" = "$REMOTE_HEAD" ]; then
    log ""
    log "推送成功: ${LOCAL_HEAD:0:7}  文件 $FILE_COUNT 个"
    log "仓库地址: https://github.com/${OWNER}/${REPO}"
else
    die "推送后校验不一致（本地 $LOCAL_HEAD / 远程 $REMOTE_HEAD）"
fi
