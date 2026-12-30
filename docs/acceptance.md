# MoonLocale Guard 验收复现指南

评审可用同一份英语购物车资源检查中文与俄语译文。英语资源只解析一次。第一次检查应通过中文并拦住俄语，修复后两份译文都应通过。

## 1. 从公开仓库运行

复验环境使用 MoonBit `1.0.0-rc1`（`moon 0.1.20261126`）和 Node.js 24。以下命令从公开仓库克隆后运行。

```sh
git clone https://github.com/sssssurf/moonlocale-guard.git
cd moonlocale-guard
moon run cmd/main -- check-many --format json-v2 examples/cart/en.json examples/cart/zh-fixed.json examples/cart/ru-broken.json
```

退出码应为 `1`。报告中的两项按输入顺序排列。

| 译文 | `status` | 预期结果 |
| --- | --- | --- |
| `zh-fixed.json` | `0` | `diagnostics` 为空 |
| `ru-broken.json` | `1` | `cart.items` 的 `n:few` 缺少 `cart`，源文参照为 `n:other` |

报告里的 `at` 和 `reference_at` 分别给出俄语译文和英语源文的原始行列。`diagnostic` 内保留消息内偏移和分支路径。

将俄语文件换成修复版，再运行同一条检查。退出码应为 `0`，两项的 `diagnostics` 均为空。

```sh
moon run cmd/main -- check-many --format json-v2 examples/cart/en.json examples/cart/zh-fixed.json examples/cart/ru-fixed.json
```

如需验证发布流水线对输入错误的处理，可在译文列表最前面加入 `examples/cart/missing.json`。该项报告 `io_error`，后续两份译文仍会检查，整个批次退出 `2`。

转义坐标可用下面的单文件示例复查。源文件先把表情写成 `\uD83D\uDE42`，再把占位符的花括号写成 Unicode 转义。报告把译文定位到第 2 行第 16 列，把源文定位到第 2 行第 39 列，即 `\u007bteam\u007d` 的开头。换成同目录的 `zh-fixed.json` 后退出 `0`。

```sh
moon run cmd/main -- check examples/locations/en.json examples/locations/zh-broken.json --format json-v2
```

Unicode 名称可用下面的示例复查。报告会给出缺失变量 `客户名`、分支路径 `渠道:邮件` 和两份文件的原始行列。换成 `zh-fixed.json` 后，命令退出 `0`。

```sh
moon run cmd/main -- check examples/unicode/en.json examples/unicode/zh-broken.json --format json-v2
```

用缺失的译文复查单文件的 JSON 错误报告。命令退出 `2`，标准输出包含 `target_io_error` 和空的 `diagnostics` 数组。

```sh
moon run cmd/main -- check examples/cart/en.json examples/cart/missing.json --format json-v2
```

检查发票示例时，第一条命令应退出 `2`，报告 `invoice.total` 的 `role:staff / n:other` 分支中存在不支持的格式名 `numbr`。第 2 行第 90 列指向这个单词的首字母。第二条命令使用已改为 `number` 的译文，应退出 `0`。

```sh
moon run cmd/main -- check --format json-v2 examples/invoice/en.json examples/invoice/zh-broken.json
moon run cmd/main -- check --format json-v2 examples/invoice/en.json examples/invoice/zh-fixed.json
```

取货示例用于核对分支改名。第一条命令退出 `1`。在 `extra_branch` 的 `at` 和 `missing_branch` 的 `reference_at` 中，应分别看到译文的 `prepared` 和源文的 `ready`，两者均从第 2 行第 38 列开始。译文缺少 `ready`，所以 `missing_branch` 的 `at` 指向第 2 行第 21 列的选择器。报告还会指出 `other` 分支的时间格式变化。第二条命令使用修复版，退出 `0`。

```sh
moon run cmd/main -- check examples/pickup/en.json examples/pickup/zh-broken.json --format json-v2
moon run cmd/main -- check examples/pickup/en.json examples/pickup/zh-fixed.json --format json-v2
```

### 独立语法检查和混合错误

暂时没有对应译文时，可以只检查一份资源。下面第一条命令退出 `2`，只报告一次发票示例的 `numbr`，坐标为第 2 行第 90 列。第二条命令检查修复版，退出 `0`，诊断数组为空。第三条命令同时遇到源文语法错误与译文缺失，退出 `2`，报告里应同时存在源文的 `invalid_pattern` 和 `target_io_error`。

```sh
moon run cmd/main -- lint --format json-v2 examples/invoice/zh-broken.json
moon run cmd/main -- lint --format json-v2 examples/invoice/zh-fixed.json
moon run cmd/main -- check examples/invoice/zh-broken.json examples/invoice/missing.json --format json-v2
```

### 批量检查独立资源

第一条命令按顺序传入语法错误、文件缺失、语法有效和重复的输入。预期退出 `2`，四项状态为 `[2, 2, 0, 2]`。第一项和第四项各定位一次 `numbr`，第二项有 `source_io_error`，第三项没有语法错误。第三项的俄语译文仍缺少变量，需用开头的 `check-many` 检出该差异。第二条命令检查两份修复版，应退出 `0`。

```sh
moon run cmd/main -- lint-many --format json-v2 examples/invoice/zh-broken.json examples/invoice/missing.json examples/cart/ru-broken.json examples/invoice/zh-broken.json
moon run cmd/main -- lint-many examples/invoice/zh-fixed.json examples/cart/ru-fixed.json --format json-v2
```

## 2. 复跑自动检查

```sh
moon check --target js --frozen --deny-warn
moon test --target js --frozen
moon test --target wasm --frozen
moon test --target wasm-gc --frozen
moon test --target native --frozen
moon build --target js --release --frozen
node scripts/smoke.mjs
node scripts/verify_unicode.mjs
node scripts/verify_batch.mjs
python scripts/verify_package.py
```

Linux 和 Windows 各运行同一组检查。每个 MoonBit 后端运行 41 项测试。发布版 CLI 覆盖六个修复示例、32 个分支回归、24 个分支组合和 54 个文件坐标，并验证文件大小、消息数和嵌套深度的临界值。新增回归覆盖空分支、转义分支键、复数偏移、选择器类型以及跨越索引边界的表情与转义。Unicode 对照覆盖 63,494 个字符。 [公开 CI](https://github.com/sssssurf/moonlocale-guard/actions)

批量压力测试为 Node.js 设置 64 MiB 老生代堆上限，用较慢的管道接收两种 JSON 报告。每次运行包含 24 份译文、96,000 条诊断和一个读取失败项，并检查目标顺序和汇总状态。同一内存设置下，还用单份包含 20,000 条缺失变量诊断的目录，核对两种 JSON 格式在单文件和批量命令中的每个消息 ID 和诊断码。提前关闭输出管道时，核对四个命令均退出 `2`。

同样的堆限制下，五组各含 20,000 条不同消息的资源分别覆盖复数、应用选择、多变量格式、嵌套复数和四分支选择。每组只改动最后一条消息，核对错误代码、消息 ID 和源文列号，随后检查未改动的文件。独立语法检查另用 20,000 条无效消息逐条核对报告。`lint-many` 混合检查三份这样的输入、一个缺失文件和一份正确资源，共产生 60,000 条语法诊断。

单条长消息压力测试在相同的堆限制下，分别用纯文本、换行转义、Unicode 转义和代理对转义构造恰好 2 MiB 的源文件。检查器需要定位末尾缺失的变量，并继续通过下一份正确译文。

打包验证需要 Python 3.12。在 Git 检出目录运行时，只有已跟踪的文件可以进入交付 ZIP。脚本比对 Git 索引中的接口文件与编译器输出，仅允许两种已知生成器首行注释的差异。脚本还会检查归档内 Markdown 相对文件链接。随后从归档重新生成并核对公开接口、重建 CLI、复跑示例、在独立 MoonBit 模块测试公开接口并生成 SHA-256。若接口声明变化，请运行 `moon info --target js --frozen`，审阅并暂存对应接口更新后再打包。CI 提供两平台的源码包和校验文件，并验证两份 ZIP 哈希一致。

将 ZIP 解压到新目录，在解压目录再次运行 `python scripts/verify_package.py` 即可复验。脚本按[交付文件清单](../scripts/package-files.txt)重建，忽略未列出的本地文件。保持清单内文件不变时，重建包的 SHA-256 应与原包相同。新增或删除交付文件时，请同步更新清单，按路径排序，每行一项。Git 检出目录还会核对清单与 MoonBit 打包结果中的已跟踪文件是否一致。

## 3. 对照项目验收项

| 验收项 | 仓库证据 |
| --- | --- |
| MoonBit 为主要实现 | JSON 与 ICU 解析、分支比较和 CLI 控制逻辑采用 MoonBit。Node.js 提供文件读写环境。 [解析器](../pattern.mbt) · [比较器](../check.mbt) · [命令行入口](../cmd/main/main.mbt) |
| 公开、可追踪 | 设计、实现、样例、验证脚本和文档的变更可从提交记录与 PR 查看。 [提交记录](https://github.com/sssssurf/moonlocale-guard/commits/main/) · [PR 记录](https://github.com/sssssurf/moonlocale-guard/pulls?q=is%3Apr) |
| 能运行、有必要测试 | README 提供六组修复前后示例。CI 编译 CLI、执行测试、对照 Unicode 属性，再从源码包验证程序和库。 [README](../README.md) · [CI 配置](https://github.com/sssssurf/moonlocale-guard/blob/main/.github/workflows/ci.yml) |
| 实质工作 | 版本记录覆盖分支比较、多语种批量检查、原始文件定位及 Unicode 名称兼容。 [更新记录](../CHANGELOG.md) |
| 开源合规 | Apache-2.0 许可及 ICU、Unicode、FormatJS、JSON 参考均可查。 [许可证](../LICENSE) · [参考说明](design.md#支持范围与参考) |
| AI 辅助可解释 | 选题、代码、测试和文档使用了 AI 辅助。可用下面的规则说明 `few` 的源文参照及两边的行列。 [设计说明](design.md) |

应用通过 `select` 传入的选项和 `=0` 等显式数值分支有固定含义，所以需要保留。`few` 是俄语复数类别，英语资源没有同名分支，工具以英语 `other` 检查该分支。报告指向译文 `n:few` 和源文 `n:other`。文件坐标针对原始 JSON，即使消息里含表情或转义，维护者也能回到文件补上 `cart`。
