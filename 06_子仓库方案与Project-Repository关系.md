# 06 「子仓库」方案与 Project / Repository 关系

> 适用：想把一个仓库拆成几块独立维护，或搞不清 GitHub 上 Project 到底算什么。
> 前置知识：能正常 `git clone` / `git submodule`，仓库基本操作见同目录 `05_新建仓库流程.md`

---

## 0. 一页速览

- GitHub **没有**「子仓库」这个概念。存储单位只有 repository，不支持在目录里嵌套独立仓库（Git 本身也不允许 `.git` 里装 `.git`）。
- 近似方案只有三条：**submodule**（指针引用）、**subtree**（内容合并）、**monorepo**（单仓库多目录）。
- **Repository = 代码 + 历史的原子存储单位**；**Project = 覆盖在一个或多个仓库之上的管理工作流层**，本身不存代码。
- 二者是**多对多**：一个 Project 可纳入多个仓库的 Issue/PR，一个仓库也可被多个 Project 引用。

---

## 1. Git 为什么不能嵌套仓库

| 事实 | 说明 |
|---|---|
| 一个目录只能有一个 `.git` | 子目录里的 `.git` 不会被父仓库跟踪，Git 会直接忽略该目录 |
| 提交/分支是全局的 | 父仓库的 commit 无法表达「子仓库在某个版本上」 |
| GitHub 无嵌套 repo UI | 网页端只展示一个仓库的树，无法把另一个 repo 挂成子节点 |

结论：只能在 Git 之上额外加一层**约定**（submodule 指针 / subtree 合并），或者干脆用一个仓库多个目录。

---

## 2. 三种近似方案对比

| 方案 | 机制 | 独立性 | 权限 | 适用场景 | 主要坑 |
|---|---|---|---|---|---|
| **Git submodule** | 父仓库只存一个指针（commit SHA），内容在 `.gitmodules` | 子仓库是独立 repo，可被多方复用 | 各自独立，不继承父仓库权限 | 子项目需独立发布、被多个父项目引用 | 克隆要 `--recurse-submodules`；CI 要显式拉取；不 pin 住 commit 就会版本漂移；GitHub 网页上只能跳转到链接，看不到嵌套目录 |
| **Git subtree** | 把另一个仓库的内容合并进父仓库的子目录，历史被合入 | 无独立 repo 身份（除非另存一份） | 只有父仓库一份权限 | 想让人一次 `git clone` 拿到全部代码 | 推回上游要 `subtree push`，命令易错 |
| **Monorepo（单仓库多目录）** | 一个 repo，多个顶层目录，各团队自守 | 完全共享 | **GitHub 不支持目录级权限**，只能整体授权 | 团队协作紧密、需原子提交、统一 CI | 仓库体积膨胀；需 CODEOWNERS + rulesets 补权限粒度 |

### 2.1 常用命令速查

```bash
# submodule：加入 / 克隆 / 更新
git submodule add <repo-url> libs/foo
git clone --recurse-submodules <parent-repo>
git submodule update --init --recursive         # 已在仓库内补拉

# subtree：加入 / 拉上游更新 / 推回上游
git subtree add   --prefix=libs/foo <repo-url> main --squash
git subtree pull  --prefix=libs/foo <repo-url> main --squash
git subtree push  --prefix=libs/foo <repo-url> main
```

### 2.2 选型建议

| 需求 | 选 |
|---|---|
| 要独立权限 / 独立版本号 / 被多方复用 | submodule（务必 pin commit） |
| 只想一次 clone 就能跑通，不介意历史混在一起 | subtree |
| 同一团队，想避免版本对齐扯皮 | monorepo + CODEOWNERS |
| 企业级目录权限控制 | GitHub 原生做不到，换 Gerrit / Perforce，或拆多仓库 + 组织级 Team |

> 补充：仓库之间的原生「关系」只有 fork 与 template，两者都不是子仓库。

---

## 3. Project 与 Repository 的关系

两者不在同一层：

| | Repository | Project（Projects v2） |
|---|---|---|
| 本质 | Git 仓库：代码 + 历史 + Issue/PR | 项目看板：Issue/PR/Draft 的**聚合视图**，后端是 GraphQL 的 Project 对象 |
| 存什么 | 全部源码与提交历史 | 不存代码，只存条目引用 + 自定义字段（状态、迭代、优先级） |
| 归属 | 用户或 Organization | 用户、Organization，或**某个仓库** |
| 关系 | — | **多对多**：一个 Project 可纳入多个仓库的 Issue/PR；一个仓库也可被多个 Project 引用 |

### 3.1 关系细节

- **仓库级 Project** 只绑定该仓库；**组织级 Project** 可跨仓库、跨团队 —— 做跨项目路线图的常规做法。
- 看板条目通过 `content` 关联具体 Issue/PR；关掉 Issue 会同步反映到看板，但**删掉 Project 不影响仓库**。
- 权限：Project 可见性独立于仓库，但条目里的内容仍受原仓库权限约束 —— 无权访问的仓库，其 Issue 内容不可见。

### 3.2 一张图

```
Organization
├── Repository A ──┐
├── Repository B ──┼──► Project 1（组织级：跨仓库路线图）
└── Repository C ──┘         ▲
          │                  │
          └──► Project 2（仓库级看板）
                    │
                    └── 条目 = Issue / PR / Draft（只存引用）
```

---

## 4. 易混淆概念对照

| 概念 | 是什么 | 不做什么 |
|---|---|---|
| **Repository** | 代码存储与协作的原子单位 | 不负责跨仓库规划 |
| **Project** | 跨仓库/单仓库的看板视图 | 不存代码，不做版本控制 |
| **Organization** | 管仓库归属与 Team 权限的容器 | 本身不存代码 |
| **Team** | 权限分组（成员集合） | 不是仓库，也不等于 Project |
| **Fork** | 派生出的独立副本（可发 PR 回上游） | 不是子仓库，历史独立 |
| **Template** | 模板仓库，`Use this template` 生成新仓库 | 与源仓库无持续关联 |

---

## 5. 一句话总结

**Repository 是存代码和留历史的原子单位，Project 是盖在一个或多个仓库之上的管理工作流层。**「子仓库」在 GitHub 不存在，只能用 submodule / subtree / monorepo 三种约定去模拟，选择依据是：要不要独立权限与独立版本。
