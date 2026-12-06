# 04 GitHub SSH 配置与 `ssh -T` 排错

> 适用环境：Windows 10 LTSC 1809（build 17763）+ Git for Windows 2.55.0 + MSYS2 OpenSSH 10.3p1
> 本文所有结论均在本机实测，非泛泛而谈。

---

## 0. 结论先行

1. **`ssh -T git@github.com` 成功时退出码是 1，不是 0。** GitHub 不提供 shell，所以连接成功后会主动返回 1。看到 `Hi <用户名>!` 就是成功，退出码 1 不代表失败。
2. **你这台机器上有三个 `ssh.exe`，行为不同。** 在 cmd / PowerShell 里默认用的是 2018 年的 Windows 自带版 `OpenSSH_for_Windows_7.7p1`，它会「认证成功但进程不退出」；在 Git Bash 里用的是 MSYS2 的 `OpenSSH_10.3p1`，正常。
3. **判断「行不行」只看一行输出，不看退出码、不看有没有报红。** 标准答案：`Hi Ocean-init! You've successfully authenticated, but GitHub does not provide shell access.`
4. **MSYS2 终端的 `HOME` 是 `/home/Aegean`，不是 `C:\Users\Aegean`。** 密钥放在 Windows 家目录下，所以 MSYS2 里裸跑 `ssh -T` 必然 `Permission denied (publickey)`。加 `-i` 指定即可临时解决，配 `~/.ssh/config` 一劳永逸（见 §4.7）。

---

## 1. `ssh -T` 到底做了什么

```bash
ssh -T git@github.com
#   │  │   │
#   │  │   └── 目标：用户 git，主机 github.com
#   │  └────── -T：不分配伪终端（No pseudo-TTY）
#   └───────── SSH 客户端
```

`-T` 的作用是**不要终端**。因为 GitHub 的 SSH 端口只用来跑 git 命令，不给你交互式 shell，分配终端纯属浪费。加上 `-T` 后，服务端只回一句提示就断开。

握手分四步，任何一步失败都是「不行」，但原因完全不同：

| 步骤 | 做什么 | 失败典型报错 |
|---|---|---|
| ① TCP 连接 | 连 `github.com:22` | `Connection timed out` / `Connection refused` |
| ② 主机密钥校验 | 比对 `known_hosts` 里 GitHub 的指纹 | `Host key verification failed` / `REMOTE HOST IDENTIFICATION HAS CHANGED` |
| ③ 公钥认证 | 用 `~/.ssh/id_ed25519` 签名，服务端比对已登记的公钥 | `Permission denied (publickey)` |
| ④ 会话 | 打印 `Hi xxx!` 后关闭 | 无输出 / 进程卡住 |

---

## 2. 判定标准：什么才算成功

| 你看到的 | 判定 | 说明 |
|---|---|---|
| `Hi Ocean-init! You've successfully authenticated...` + 退出码 1 | ✅ 成功 | 退出码 1 是 GitHub 的约定，正常 |
| 同样的话，但**光标一直不回来**（命令卡住） | ⚠️ 客户端 bug | 见 §4.4，换 ssh 客户端即可 |
| `Permission denied (publickey)` | ❌ 公钥没生效 | 见 §4.2 |
| `Host key verification failed` | ❌ 主机密钥不匹配 | 见 §4.3 |
| `Connection timed out` / `Could not resolve hostname` | ❌ 网络不通 | 见 §4.5 |

验证「真的成功」的可靠办法（绕开退出码）：

```bash
ssh -T git@github.com 2>&1 | grep -q "successfully authenticated" && echo "SSH OK" || echo "SSH FAILED"
```

---

## 3. 本机实测现状

| 位置 | 版本 | 实测结果 |
|---|---|---|
| Git Bash 里的 `ssh` → `/usr/bin/ssh`（MSYS2） | `OpenSSH_10.3p1, OpenSSL 3.5.7` | ✅ 输出 `Hi Ocean-init!`，退出码 1，立即返回 |
| `C:\Windows\System32\OpenSSH\ssh.exe`（系统自带） | `OpenSSH_for_Windows_7.7p1, LibreSSL 2.6.5`（2018 年） | ⚠️ 认证成功并打印 `Hi Ocean-init!`，随后打印 `GetConsoleMode on STD_INPUT_HANDLE failed with 6`，**进程不退出**（实测 2 分 39 秒仍挂着） |
| git 调用的 ssh | 取决于 PATH 里第一个 `ssh` | 在 Git Bash 中即 `/usr/bin/ssh`，所以 `git push` 正常 |
| MSYS2 终端的 `$HOME` | `/home/Aegean`（= `C:\msys64\home\Aegean`） | ❌ 该目录下**没有私钥**，裸跑 `ssh -T` 必报 `Permission denied (publickey)`，见 §4.7 |
| Windows 家目录的 `$HOME` | `C:\Users\Aegean` | ✅ 私钥在此，`ssh -i` 指定后可认证 |

其他实测数据：

| 项目 | 值 |
|---|---|
| git 版本 | `2.55.0.windows.3`（PortableGit，随 WorkBuddy 分发） |
| 私钥 | `C:\Users\Aegean\.ssh\id_ed25519`，ed25519，**无 passphrase**（`ssh-keygen -y -P ""` 可直接读出公钥） |
| 公钥注释 | `github-win-ltsc` |
| 私钥 ACL | `SYSTEM:(F)`、`Administrators:(F)`、`Aegean:(F)` —— 合规，不会触发 `UNPROTECTED PRIVATE KEY FILE` |
| `~/.ssh/config` | 不存在 |
| `known_hosts` | 含 `github.com`、`[ssh.github.com]:443`、`57.155.223.240` |
| 实际连接 IP | `57.155.223.240`（代理/加速节点，非 GitHub 原生 IP），主机密钥与 GitHub 官方 ed25519 指纹一致，校验通过 |

**为什么 Windows 7.7 会卡住**：这是老版本的已知缺陷——当 stdin 不是真实控制台时，`GetConsoleMode` 调用失败，客户端在会话结束后没有正确关闭通道，进程挂住。你的 `git push` 不受影响，因为 git 只在 Git Bash（10.3）环境里跑 ssh。

---

## 4. 六类症状 → 原因 → 修复

### 4.1 退出码 1，但其实成功了

```bash
$ ssh -T git@github.com
Hi Ocean-init! You've successfully authenticated, but GitHub does not provide shell access.
$ echo $?
1                      # ← 这是正常的
```

**不要修。** 只有 `Hi <用户名>!` 那一行才是判据。脚本里判断请用 §2 的 `grep -q` 写法。

### 4.2 `Permission denied (publickey)`

公钥没被 GitHub 认可。按顺序查：

```bash
# ① 客户端到底拿了哪把钥匙（-v 看最后几行）
ssh -vT git@github.com 2>&1 | grep -E "Offering|Server accepts|Trying private"

# ② 服务端认的是哪个账号
ssh -T git@github.com        # 输出 Hi 后面的名字必须是你预期的账号

# ③ 本地公钥与网页端登记的指纹是否一致
ssh-keygen -lf ~/.ssh/id_ed25519.pub
```

常见根因：

| 根因 | 表现 | 修复 |
|---|---|---|
| 公钥没粘贴到 GitHub | 网页端 Settings → SSH keys 为空 | 复制 `cat ~/.ssh/id_ed25519.pub` 全文（**含 `ssh-ed25519 ` 前缀和注释**），粘贴保存 |
| 粘到了错误账号 | `Hi` 后面是别人的名字 | 换账号重新添加 |
| 私钥不在默认路径 | `-v` 里没出现 `Offering public key` | 用 `-i` 指定，或写进 `~/.ssh/config`（见 §6） |
| 公钥被截断/换行 | 网页端显示指纹与 `ssh-keygen -lf` 不符 | 删掉重加，确保单行完整 |
| 同一主机多把钥匙，用错了 | `Offering` 里出现的是别的 key | `ssh -i ~/.ssh/id_ed25519 -T git@github.com` 显式指定 |

### 4.3 `Host key verification failed` / 指纹变更告警

`known_hosts` 里存的 GitHub 指纹和当前连到的服务器不一致。代理换节点、DNS 被劫持都会触发。

```bash
# 删掉旧的 github 记录（Git Bash）
ssh-keygen -R github.com
ssh-keygen -R "[ssh.github.com]:443"
ssh -T git@github.com          # 重新接受指纹
```

GitHub 官方 ed25519 指纹（核对用）：

```
SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU
```

⚠️ 如果指纹和上面**不一致**，说明连接被中间人替换，**不要输入 `yes`**，先解决网络/代理问题。

### 4.4 命令卡住不返回（本机最可能踩的坑）

现象：`Hi Ocean-init!` 打印出来后，光标一直闪，命令不结束。

| 场景 | 原因 | 修复 |
|---|---|---|
| 在 cmd / PowerShell 里执行 | 系统自带 `OpenSSH 7.7p1` 的通道关闭缺陷 | **改用 Git Bash**，或用 §6 的方式把 git 指向新版 ssh |
| 在 Git Bash 里仍卡住 | PATH 被改成指向系统 ssh | `which ssh` 确认，`export PATH="/usr/bin:$PATH"` |

快速自检：

```bash
ssh -V        # 看到 7.7p1 → 就是它的问题；看到 10.3p1 → 客户端没问题
which -a ssh  # 列出所有 ssh，第一个就是被调用的那个
```

**推荐做法**：所有 git / ssh 操作统一在 **Git Bash** 里做，不要混用 cmd、PowerShell、VS Code 终端。

### 4.5 `Connection timed out` / `Could not resolve hostname`

22 端口被封或 DNS 污染（国内常见）。走 443 端口：

```bash
ssh -T -p 443 git@ssh.github.com
```

返回 `Hi Ocean-init!` 就说明 443 通。固化到配置见 §6。

### 4.6 `Bad permissions` / `UNPROTECTED PRIVATE KEY FILE`

Windows 上私钥被其他用户可读时，OpenSSH 会拒绝使用。

```powershell
# 在 PowerShell（管理员）里执行
icacls "$env:USERPROFILE\.ssh\id_ed25519" /inheritance:r
icacls "$env:USERPROFILE\.ssh\id_ed25519" /grant:r "$env:USERNAME:(F)"
icacls "$env:USERPROFILE\.ssh\id_ed25519" /grant:r "SYSTEM:(F)"
```

本机当前 ACL 已合规，无需执行。检查命令：

```powershell
& C:\Windows\System32\icacls.exe "$env:USERPROFILE\.ssh\id_ed25519"
```

---

## 4.7 MSYS2 终端的 `HOME` 陷阱（本机实际根因）

### 现象

在 **MSYS2 UCRT64** 终端里：

```bash
$ ssh -T git@github.com
git@github.com: Permission denied (publickey).

$ ssh-keygen -lf ~/.ssh/id_ed25519.pub
ssh-keygen: /home/Aegean/.ssh/id_ed25519.pub: No such file or directory
```

同样的命令在 Git Bash 里正常。

### 根因

MSYS2 的 `HOME` 由 `/etc/nsswitch.conf` 的 `db_home: cygwin desc` 决定，取到的是 **`/home/Aegean`**（实际路径 `C:\msys64\home\Aegean`），而密钥生成在 **`C:\Users\Aegean\.ssh`**。两套家目录，ssh 在 MSYS2 里找不到私钥，只能空手去敲 GitHub → `publickey` 被拒。

`ssh-keygen` 报的路径 `/home/Aegean/.ssh/...` 就是最直接的证据。

### 验证

```bash
echo $HOME                 # /home/Aegean
ls -la ~/.ssh              # 只有 known_hosts，没有 id_ed25519
ls -la /c/Users/Aegean/.ssh   # 私钥在这里
```

### 修复：给 MSYS2 写一份 `~/.ssh/config` 指向 Windows 私钥

```bash
mkdir -p ~/.ssh && chmod 700 ~/.ssh
```

写入 `C:\msys64\home\Aegean\.ssh\config`：

```sshconfig
Host github.com
    HostName github.com
    User git
    IdentityFile C:/Users/Aegean/.ssh/id_ed25519
    IdentitiesOnly yes

Host github-443
    HostName ssh.github.com
    Port 443
    User git
    IdentityFile C:/Users/Aegean/.ssh/id_ed25519
    IdentitiesOnly yes
```

验证：

```bash
ssh -T git@github.com        # Hi Ocean-init!  ← 不再需要 -i
git -C /c/Users/Aegean/Desktop/software_study_test/WorkBuddy/chat/recorder ls-remote origin
```

### 为什么用 config 而不是复制私钥

| 方案 | 私钥副本数 | 轮换成本 | 泄露面 | 结论 |
|---|---|---|---|---|
| `~/.ssh/config` 指过去 | 1 | 换一次钥匙，两处同时生效 | 小 | ✅ 推荐 |
| 把私钥 `cp` 到 `/home/Aegean/.ssh` | 2 | 要同步改两处，易漏 | 翻倍 | ❌ |
| 软链接 `/home/Aegean/.ssh/id_ed25519` → Windows 私钥 | 1 | 自动同步 | 小 | ⭕ 可行，但 Windows 建符号链接需开发者模式/管理员 |
| 改 `HOME=/c/Users/Aegean` | 1 | — | 小 | ❌ 会影响 MSYS2 的 `.bashrc`、`.config`、包管理配置 |

### 顺带：`ssh-keygen -lf` 在 MSYS2 里要用绝对路径

```bash
ssh-keygen -lf /c/Users/Aegean/.ssh/id_ed25519.pub
# 256 SHA256:C/IymQd3qZjIyK4Mb13KERxh05CpmtFrmkBZ/VmMZAI github-win-ltsc
```

这条命令只是**读取本地公钥算指纹**，与连接无关，路径写错不影响认证结果——容易误判成「钥匙坏了」。

---

## 5. 推荐工作流（Git Bash 一条龙）

```bash
# ── 一次性：确认身份 ──
ssh -T git@github.com            # 期望：Hi Ocean-init!（退出码 1 正常）

# ── 一次性：绑定远程（本仓库已完成）──
git remote -v                    # 期望：origin  git@github.com:Ocean-init/recorder.git

# ── 每次提交 ──
git add -A
git commit -m "中文提交信息"
git push
```

---

## 6. 可选优化：`~/.ssh/config`

免去每次敲 `-i` / `-p 443`，也让 git 固定用新版 ssh：

```sshconfig
# C:\Users\Aegean\.ssh\config
Host github.com
    HostName github.com
    User git
    IdentityFile ~/.ssh/id_ed25519
    IdentitiesOnly yes

# 22 端口被封时的兜底：ssh -T github-443
Host github-443
    HostName ssh.github.com
    Port 443
    User git
    IdentityFile ~/.ssh/id_ed25519
    IdentitiesOnly yes
```

配好后：

```bash
ssh -T github.com         # 正常
ssh -T github-443         # 走 443
```

若想让 git 强制使用 MSYS2 的 ssh（彻底绕开系统 7.7）：

```bash
git config --global core.sshCommand "C:/msys64/usr/bin/ssh.exe"
```

> 注意：本机 git 来自 WorkBuddy 的 PortableGit，已在 Git Bash 环境下自动使用新版 ssh，一般**不需要**这条配置。仅在 cmd/PowerShell 里跑 git 且遇到卡住时再加。

---

## 7. 排错速查清单

```bash
ssh -V                                        # 客户端版本（7.7p1 = 老版，10.3p1 = 正常）
which -a ssh                                  # 实际调用的是哪个 ssh
ssh -vT git@github.com                        # 全量握手日志
ssh -T git@github.com 2>&1 | grep successfully  # 机器可判定的成功检查
ssh-keygen -lf ~/.ssh/id_ed25519.pub          # 本地公钥指纹
ssh-add -l                                    # agent 里有没有钥匙（本机未用 agent，报错正常）
git remote -v                                 # 远程地址是否为 git@ 形式
GIT_TRACE=1 git ls-remote origin              # git 实际执行的 ssh 命令
```

---

## 8. 附：本次实测日志摘录

Windows 自带 ssh（7.7p1）认证成功但卡住：

```
debug1: Offering public key: ED25519 SHA256:C/IymQd3qZjIyK4Mb13KERxh05CpmtFrmkBZ/VmMZAI C:\\Users\\Aegean/.ssh/id_ed25519
debug1: Server accepts key: pkalg ssh-ed25519 blen 51
debug1: Authentication succeeded (publickey).
Authenticated to github.com ([57.155.223.240]:22).
debug1: Entering interactive session.
GetConsoleMode on STD_INPUT_HANDLE failed with 6
Hi Ocean-init! You've successfully authenticated, but GitHub does not provide shell access.
→ 此后进程不退出，timeout 30s 后被杀（EXIT=124）
```

Git Bash 的 ssh（10.3p1）同一命令：

```
Hi Ocean-init! You've successfully authenticated, but GitHub does not provide shell access.
EXIT=1        ← 正常
```

---

## 要点小结

- `Hi <用户名>!` 是唯一判据，退出码 1 属正常。
- Windows 自带 OpenSSH 7.7p1 会「认证成功但卡住」，统一用 Git Bash 的 10.3p1。
- 三类高频失败：公钥未登记（`Permission denied`）、主机指纹冲突（`Host key verification failed`）、22 端口被封（走 `ssh.github.com:443`）。
- 本机私钥 ACL 合规、无 passphrase、git 已能正常 push，SSH 链路本身是通的。

## 下一步

1. 在 **Git Bash** 里跑一次 `ssh -T git@github.com`，确认输出 `Hi Ocean-init!`。
2. 若仍报错，把 `ssh -vT git@github.com` 最后 10 行贴出来对照 §4 定位。
3. 日常提交统一在 Git Bash 里完成，不要在多个终端间混用。
