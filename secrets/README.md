# Secrets、SSH、GPG 与 GitHub 凭据方案

本文档记录本仓库的密钥与凭据体系设计、模块分布及日常运维手册（新机接入、令牌轮换、GPG 子密钥维护）。所有命令默认使用 **Nushell**。

## 设计原则

1. **职责隔离**：主机解密、跨机 SSH 登录、GitHub 认证、Git 提交签名、Nix API 限流各自使用独立凭据，不混用。
2. **一机一钥、私钥不出本机**：SSH 私钥在各主机本地生成，不放入 `nix-secrets` 跨机分发；某台设备丢失时可单独吊销。
3. **主机级无交互解密**：系统级 agenix secret 统一使用各主机无密码的 `/etc/ssh/ssh_host_ed25519_key` 解密，保证无人值守重启与远程部署不会卡在口令输入。
4. **禁止全局 Shell 注入高权限凭据**：不在 Bash/Zsh/Nushell 启动脚本中加载全局 `GITHUB_TOKEN` / API Key（防止任意子进程与 CLI AI Agent 从环境变量或 `/proc/<pid>/environ` 读取）；交互式凭据由系统 Keyring / Bitwarden 托管。
5. **最小暴露与防误提交**：私有 `secrets` flake input 不映射到 `/etc/nix/inputs/`；`outputs/dev/checks.nix` 启用 `gitleaks` pre-commit hook 拦截明文凭据。

## 整体架构

```mermaid
flowchart TB
    subgraph repo["woxQAQ/nix-secrets (私有仓库)"]
        S_NIX["secrets.nix<br/>(管理员公钥 + 各主机 host key)"]
        S_TOK["nix-access-tokens.age<br/>(0 写权限 Fine-grained PAT)"]
    end

    subgraph host["目标主机 (NixOS / macOS)"]
        HKEY["/etc/ssh/ssh_host_ed25519_key"] -->|agenix 解密 0440| R_TOK["/run/agenix/nix-access-tokens"]
        R_TOK -->|"!include"| NIX["nix-daemon / nix CLI"]

        SSHD["sshd (禁密码 / 禁 root / 禁 X11 / AllowUsers)"]
        AUTH["lib/ssh-keys.nix<br/>(集中声明的用户登录公钥)"] --> SSHD

        SSH_CLI["~/.ssh/config<br/>(IdentitiesOnly / confirm 2h / HashKnownHosts)"]
        SSH_GH["~/.ssh/id_ed25519_github<br/>(本机独立生成)"] --> SSH_CLI

        GPG_SUB["GPG 子密钥 [S] 4E917344775115A2!<br/>(主密钥离线, TTL 30m / 2h)"] --> GIT["git commit -S"]
        KEYRING["GNOME Keyring / macOS Keychain"] --> GH["gh CLI (git_protocol = ssh)"]
    end

    S_TOK --> HKEY
```

## 模块与文件映射

| 领域            | 关键文件                                                                                                                                                                                                           | 职责                                                                                                                                                                                                                 |
| --------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Agenix（Linux） | `secrets/linux.nix`、`outputs/woxQAQ.nix`、`outputs/selfcloud.nix`                                                                                                                                                 | 使用主机 host key 解密；存在 `nix-access-tokens.age` 时自动挂载 `0440 root:wheel` 并写入 `nix.extraOptions`                                                                                                          |
| Agenix（macOS） | `secrets/darwin.nix`、`outputs/woxDarwin.nix`、`outputs/darwin-m1.nix`                                                                                                                                             | 同上（`0440 root:staff`），并记录 `activate-agenix` launchd 日志                                                                                                                                                     |
| Nix 输入隔离    | `modules/public/system.nix`                                                                                                                                                                                        | 生成 `/etc/nix/inputs/*` 时显式 `removeAttrs inputs [ "secrets" ]`                                                                                                                                                   |
| SSH 授权公钥    | `lib/ssh-keys.nix`                                                                                                                                                                                                 | 集中维护允许登录各主机的用户 SSH 公钥（已移除 `root@woxMac`）                                                                                                                                                        |
| SSH 服务端      | `modules/x86_64-linux/system/ssh.nix`、`modules/x86_64-linux/system/users.nix`、`modules/x86_64-linux/desktop/security.nix`、`hosts/selfcloud/default.nix`、`hosts/woxMac/default.nix`、`hosts/cua-vm/default.nix` | 统一禁用密码/键盘交互登录、禁 root、禁 `X11Forwarding`、限制 `AllowUsers`                                                                                                                                            |
| SSH 客户端      | `home/public/ssh.nix`                                                                                                                                                                                              | 全局 `IdentitiesOnly`、`AddKeysToAgent = "confirm 2h"`、`HashKnownHosts = true`、`ServerAliveInterval = 60`；`github.com` 优先 `~/.ssh/id_ed25519_github`（回退 `~/.ssh/id_ed25519`）                                |
| GPG 与签名      | `home/public/gpg.nix`、`home/public/git.nix`、`modules/x86_64-linux/desktop/security.nix`、`modules/x86_64-linux/desktop/greetd.nix`、`modules/aarch64-darwin/security.nix`                                        | 声明式 `gpg.conf` 与 `signing.key = "4E917344775115A2!"`；Linux 由系统 `programs.gnupg.agent`（`pinentry-qt`）管理，macOS 由 Home Manager `services.gpg-agent`（`pinentry_mac`）管理，缓存均为 30 分钟 / 最大 2 小时 |
| Shell 集成      | `home/public/shell/zsh.nix`、`home/public/shell/nu/default.nix`                                                                                                                                                    | 交互式 TTY 下自动设置 `GPG_TTY`；不覆盖 `SSH_AUTH_SOCK`、不加载全局 `private.nu`                                                                                                                                     |
| GitHub CLI      | `home/public/gh.nix`                                                                                                                                                                                               | 统一定义 `programs.gh`（`git_protocol = "ssh"`）与 `programs.gh-dash`                                                                                                                                                |
| 防泄漏闸门      | `outputs/dev/checks.nix`                                                                                                                                                                                           | `git-hooks` 启用 `gitleaks`，在 commit 阶段拦截明文密钥                                                                                                                                                              |

## 四层凭据细则

### 1. Agenix 与 `woxQAQ/nix-secrets`

`secrets/linux.nix` 与 `secrets/darwin.nix` 只依赖各主机的 `/etc/ssh/ssh_host_ed25519_key`，并通过 `builtins.pathExists "${secrets}/nix-access-tokens.age"` 按需启用 `nix-access-tokens`：

- `nix-access-tokens.age` 尚未推送前，`age.secrets` 为空，所有主机均可正常求值与切换；
- 推送并运行 `just bump-secrets` 后，系统自动解密至 `/run/agenix/nix-access-tokens`（权限 `0440`），并通过 `nix.extraOptions` 追加：
  ```text
  !include /run/agenix/nix-access-tokens
  ```
- 使用 `!include` 可避免将明文 token 写入 `/nix/store`，且在首次 bootstrap 阶段文件尚未存在时不会阻断 Nix 启动。

`nix-secrets/secrets.nix` 推荐结构（按主机最小权限分配）：

```nix
let
  admin = "ssh-ed25519 <管理员公钥>";

  woxQAQ = "ssh-ed25519 <woxQAQ /etc/ssh/ssh_host_ed25519_key.pub>";
  selfcloud = "ssh-ed25519 <selfcloud /etc/ssh/ssh_host_ed25519_key.pub>";
  woxMac = "ssh-ed25519 <woxMac /etc/ssh/ssh_host_ed25519_key.pub>";
  woxMacM1 = "ssh-ed25519 <woxMac-m1 /etc/ssh/ssh_host_ed25519_key.pub>";

  allHosts = [
    woxQAQ
    selfcloud
    woxMac
    woxMacM1
  ];
in
{
  "nix-access-tokens.age".publicKeys = [ admin ] ++ allHosts;
  # 未来若有 selfcloud 专用服务凭据，仅授权 [ admin selfcloud ]
}
```

### 2. SSH 体系

- **登录访问**：仅 `lib/ssh-keys.nix` 中列出的设备用户公钥允许 SSH 登录 NixOS 主机与 `cua-vm`。
- **SSH Agent**：桌面环境使用 OpenSSH `ssh-agent`（禁用 `gcr-ssh-agent` 与 `gpg-agent` SSH 支持，避免 `SSH_AUTH_SOCK` 冲突）；`AddKeysToAgent = "confirm 2h"` 要求每次使用私钥前弹出确认，且 2 小时后自动过期。确认弹窗由 `programs.ssh.askPassword` 指定的 `gcr4-ssh-askpass` 提供（`enableAskPassword = true`；纯 Wayland 主机 `xserver.enable = false` 会让 NixOS 默认导出空 `SSH_ASKPASS`，导致 agent 报 `agent refused operation`）。
- **GitHub 认证**：每台主机在本地生成独立的 `~/.ssh/id_ed25519_github` 并单独注册到 GitHub Authentication Keys。

### 3. GPG 签名体系

- **密钥拓扑**：主密钥为 `ed25519`（仅 `[C]` Certify，永不过期，**离线保存**）；日常机器仅导入 2 年有效期的 `[S]`（`ed25519` 签名）和 `[E]`（`cv25519` 加密）子密钥（`gpg -K` 中主密钥显示为 `sec#`）。
- **Git 集成**：`home/public/git.nix` 声明 `signing.format = "openpgp"`、`signing.key = "4E917344775115A2!"`（末尾 `!` 强制锁定该签名子密钥）与 `signByDefault = true`。
- **跨平台 Agent**：
  - NixOS：`modules/x86_64-linux/desktop/security.nix` 与 `greetd.nix` 启用 `programs.gnupg.agent`（`pinentry-qt`）；
  - macOS：`home/public/gpg.nix` 启用 Home Manager `services.gpg-agent`（`pinentry_mac`），`modules/aarch64-darwin/security.nix` 不再重复注册 launchd agent。

### 4. GitHub Token 体系

严格拆分为三类凭据，彻底淘汰全局 Classic PAT：

| 用途                                 | 凭据类型                  | 权限                                           | 存放位置                                         |
| ------------------------------------ | ------------------------- | ---------------------------------------------- | ------------------------------------------------ |
| Nix `flake` / API 限流（5000 req/h） | Fine-grained PAT（90 天） | 仅 Public Repositories (read-only)，0 写权限   | `nix-secrets/nix-access-tokens.age`              |
| 日常 `gh` CLI 与更新脚本             | OAuth Token               | 默认最小 scope（`repo` / `read:org` / `gist`） | GNOME Keyring / macOS Keychain                   |
| 服务器拉取私有 `nix-secrets`（可选） | Repository Deploy Key     | `woxQAQ/nix-secrets` 单仓库只读                | 仅目标服务器本地 `~/.ssh/id_ed25519_nix_secrets` |

## 运维手册（Nushell）

### 新主机接入

1. **收集新主机 SSH Host 公钥**：
   ```nu
   cat /etc/ssh/ssh_host_ed25519_key.pub
   ```
2. **授权主机解密 `nix-secrets`**：将该公钥加入私有仓库 `nix-secrets/secrets.nix`，重新加密并推送：
   ```nu
   agenix -r
   git add -A; git commit -m "chore: add host key for <hostname>"; git push
   ```
   回到 `nixos-config` 刷新锁文件：
   ```nu
   just bump-secrets
   ```
3. **（如需从该机 SSH 登录其他主机）** 将新机 `~/.ssh/id_ed25519.pub` 加入 `lib/ssh-keys.nix`（如同步给 `cua-vm` 需同步更新 `tests/computer-use.nix` 的 `authorizedKeysCount`）。
4. **在本机独立生成并上传 GitHub SSH Key**：
   ```nu
   hide-env -i GITHUB_TOKEN GH_TOKEN
   gh auth login -h github.com -p ssh -w -s admin:public_key

   let host = (sys host).hostname
   let key_path = ("~/.ssh/id_ed25519_github" | path expand)
   ssh-keygen -t ed25519 -a 100 -C $"woxQAQ@($host)-github" -f $key_path
   gh ssh-key add $"($key_path).pub" -t $"($host)-github" --type authentication

   gh auth refresh --reset-scopes
   ```
5. **导入 GPG 子密钥**（仅从离线备份导入公钥、子私钥与信任库，**切勿导入 `master-secret.asc`**）：
   ```nu
   gpg --import public.asc subkeys-secret.asc
   gpg --import-ownertrust ownertrust.txt
   gpg -K --keyid-format=long   # 确认主密钥为 sec#，[S] 子密钥为 4E917344775115A2
   ```

### 创建 / 轮换 Nix `access-tokens`（每 90 天）

GitHub 不支持通过 `gh` 创建 Fine-grained PAT，需在网页生成后写入 `nix-secrets`：

1. 打开 `https://github.com/settings/personal-access-tokens/new`：
   - Repository access：选择 **Public Repositories (read-only)**
   - Permissions：全部留空（0 写权限）
   - Expiration：90 days
2. 在 `nix-secrets` 仓库中编辑加密文件（内容仅一行 `access-tokens = github.com=github_pat_...`）：
   ```nu
   agenix -e nix-access-tokens.age
   git add nix-access-tokens.age; git commit -m "chore: rotate nix-access-tokens"; git push
   ```
3. 在 `nixos-config` 刷新并切换：
   ```nu
   just bump-secrets
   just switch          # NixOS
   # just switch-darwin # macOS
   ```
4. 验证生效后，在网页端吊销过期/旧 Token：
   ```nu
   nix config show access-tokens
   ```

### GPG 离线主密钥生成与子密钥续期

#### 首次生成（参考备份流程）

```nu
$env.GPG_TTY = (^tty | str trim)
gpg --quick-generate-key "woxQAQ <woxqaq@gmail.com>" ed25519 cert never
gpg -K --keyid-format=long

let fpr = "<40位主密钥指纹>"
gpg --quick-add-key $fpr ed25519 sign 2y
gpg --quick-add-key $fpr cv25519 encr 2y

# 导出到内存盘 /dev/shm，备份至离线介质/Bitwarden 后立即清理
let backup_dir = (mktemp -d -p /dev/shm gpg-backup.XXXXXX)
^chmod 700 $backup_dir
gpg --export-secret-keys --armor $fpr | save -f ($backup_dir | path join "master-secret.asc")
gpg --export-secret-subkeys --armor $fpr | save -f ($backup_dir | path join "subkeys-secret.asc")
gpg --export --armor $fpr | save -f ($backup_dir | path join "public.asc")
gpg --export-ownertrust | save -f ($backup_dir | path join "ownertrust.txt")
cp ($"~/.gnupg/openpgp-revocs.d/($fpr).rev" | path expand) ($backup_dir | path join "revocation.rev")

# 确认离线备份无误后，从日常机器剥离主私钥
gpg --delete-secret-keys $fpr
gpg --import ($backup_dir | path join "subkeys-secret.asc")
rm -rfp $backup_dir
```

#### 2 年期子密钥到期续期

在临时内存盘 `GNUPGHOME` 中加载离线主密钥延长子密钥有效期，不污染日常 keyring：

```nu
let tmp_gpg = (mktemp -d -p /dev/shm gpg-renew.XXXXXX)
^chmod 700 $tmp_gpg

with-env { GNUPGHOME: $tmp_gpg, GPG_TTY: (^tty | str trim) } {
    gpg --import /path/to/offline/master-secret.asc
    gpg -K --with-subkey-fingerprints

    let fpr = "<40位主密钥指纹>"
    let sign_fpr = "<40位签名子密钥指纹>"
    let encr_fpr = "<40位加密子密钥指纹>"

    gpg --quick-set-expire $fpr 2y $sign_fpr $encr_fpr
    gpg --export --armor $fpr | save -f ($tmp_gpg | path join "public-renewed.asc")
}

# 将续期后的公钥导入日常 keyring 并同步到 GitHub（如需要）
gpg --import ($tmp_gpg | path join "public-renewed.asc")
rm -rfp $tmp_gpg
```

### `gh` 密钥管理与权限回收

平时保持 `gh` 为默认最小 scope，仅在增删 SSH/GPG key 时临时提权并在完成后立即收回：

```nu
hide-env -i GITHUB_TOKEN GH_TOKEN
gh auth refresh -s admin:public_key,admin:gpg_key

# 上传 / 查看 / 清理
gpg --armor --export $fpr | gh gpg-key add - -t "woxQAQ-ed25519"
gh ssh-key list
gh gpg-key list
# gh ssh-key delete <ID>
# gh gpg-key delete <ID>

# 操作完成后收回临时 admin scope
gh auth refresh --reset-scopes
gh auth status
```

> 若使用 `gh repo deploy-key add <key.pub> -R woxQAQ/nix-secrets -t "<title>"`（默认只读）为服务器添加 Deploy Key，需注意该 key 绑定在 GitHub CLI OAuth 授权下，撤销 GitHub CLI 授权会一并移除该 Deploy Key。

## 切换后验证清单

```nu
# 1. agenix 解密与权限（应为 0440）
ls -l /run/agenix/

# 2. Nix 已通过 !include 加载 access-tokens
nix config show access-tokens

# 3. /etc/nix/inputs/ 不应暴露 secrets
ls /etc/nix/inputs/ | where name == "secrets"

# 4. SSH 连接到 GitHub（应使用 id_ed25519_github 并触发 confirm 确认）
ssh -T git@github.com

# 5. Git GPG 签名（应使用 4E917344775115A2! 且验证通过）
git config --get user.signingkey
git config --get commit.gpgsign

# 6. gh 已存入系统 Keyring 且未依赖环境变量
gh auth status
```
