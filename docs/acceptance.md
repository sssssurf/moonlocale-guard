# MoonLocale Guard 验收复现指南

评审可用同一份英语购物车资源检查中文与俄语译文。英语资源只解析一次。第一次检查应通过中文并拦住俄语，修复后两份译文都应通过。

## 1. 从公开仓库运行

需要 MoonBit 工具链和 Node.js 24。以下命令在仓库根目录运行。

```sh
git clone https://github.com/sssssurf/moonlocale-guard.git
cd moonlocale-guard
moon run cmd/main -- check-many --format json examples/cart/en.json examples/cart/zh-fixed.json examples/cart/ru-broken.json
```

退出码应为 `1`。报告中的两项按输入顺序排列。

| 译文 | `status` | 预期结果 |
| --- | --- | --- |
| `zh-fixed.json` | `0` | `diagnostics` 为空 |
| `ru-broken.json` | `1` | `cart.items` 的 `n:few` 缺少 `cart`，源文参照为 `n:other` |

将俄语文件换成修复版，再运行同一条检查。退出码应为 `0`，两项的 `diagnostics` 均为空。

```sh
moon run cmd/main -- check-many --format json examples/cart/en.json examples/cart/zh-fixed.json examples/cart/ru-fixed.json
```

如需验证发布流水线对输入错误的处理，可在译文列表最前面加入 `examples/cart/missing.json`。该项报告 `io_error`，后续两份译文仍会检查，整个批次退出 `2`。

## 2. 复跑自动检查

```sh
moon check --target js --frozen --deny-warn
moon test --target js --frozen
moon test --target wasm --frozen
moon test --target wasm-gc --frozen
moon test --target native --frozen
moon build --target js --release --frozen
node scripts/smoke.mjs
```

核心库每个后端运行 14 项测试。命令行脚本验证三个修复前后示例、32 个生成的分支缺失案例，以及批次中通过、契约差异、文件读取失败和语法错误的组合。 [公开 CI](https://github.com/sssssurf/moonlocale-guard/actions)

## 3. 对照项目验收项

| 验收项 | 仓库证据 |
| --- | --- |
| MoonBit 为主要实现 | JSON 与 ICU 解析、分支比较和 CLI 控制逻辑采用 MoonBit。Node.js 提供文件读写环境。 [解析器](../pattern.mbt) · [比较器](../check.mbt) · [命令行入口](../cmd/main/main.mbt) |
| 公开、可追踪 | 设计、实现、样例、验证脚本和文档的变更可从提交记录与 PR 查看。 [提交记录](https://github.com/sssssurf/moonlocale-guard/commits/main/) · [PR 记录](https://github.com/sssssurf/moonlocale-guard/pulls?q=is%3Apr) |
| 能运行、有必要测试 | README 提供三个修复前后示例，CI 编译发布版 CLI 并执行测试。 [README](../README.md) · [CI 配置](../.github/workflows/ci.yml) |
| 本期实质工作 | 版本记录给出首版分支比较与本版多译文检查的交付内容。 [更新记录](../CHANGELOG.md) |
| 开源合规 | Apache-2.0 许可与 ICU、FormatJS 语法参考均可查。 [许可证](../LICENSE) · [参考说明](../README.md#许可证与参考) |
| AI 辅助可解释 | 下面两条规则可用上面的俄语示例复述。 [设计说明](design.md) |

应用通过 `select` 传入的选项和 `=0` 等显式数值分支有固定含义，所以需要保留。`few` 属于目标语言的复数类别，源文没有同名分支时，以源文 `other` 的变量约定检查它。报告因此同时给出译文 `n:few` 和源文 `n:other`，维护者可以直接补回 `cart`。
