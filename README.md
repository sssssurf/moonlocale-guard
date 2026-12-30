# MoonLocale Guard

用 MoonBit 检查 ICU MessageFormat 翻译资源。它在发布前定位丢失的消息、变量或选择分支，给出源文和译文在原始 JSON 中的行列。核心库可嵌入其他 MoonBit 程序，CLI 可批量检查并用退出码接入 CI。

## 快速开始

安装 MoonBit 工具链和 Node.js，然后在仓库根目录运行以下命令。验证环境使用 MoonBit `1.0.0-rc1`（`moon 0.1.20261126`）和 Node.js 24。 [MoonBit 安装指南](https://www.moonbitlang.com/download/)

如果编译时出现 `Unexpected key 'pkgtype'`，请用 `moon version --all` 查看实际使用的工具链，切换到支持该清单语法的版本后重试。

```sh
moon run cmd/main -- check examples/notifications/en.json examples/notifications/zh-broken.json
moon run cmd/main -- check examples/notifications/en.json examples/notifications/zh-fixed.json
```

第一条命令退出 `1`，报告管理员的复数通知分支缺少 `team`，并给出两个 JSON 文件的行和列。第二条命令退出 `0`。

### 只有一份资源时

在译文还没交付时，可用 `lint` 先检查源文。它也适合单独检查翻译平台导出的文件。下面两条命令依次检查有拼写错误和已修复的发票资源。

```sh
moon run cmd/main -- lint examples/invoice/zh-broken.json --format json-v2
moon run cmd/main -- lint examples/invoice/zh-fixed.json --format json-v2
```

第一条命令退出 `2`，报告 `invoice.total` 的 `role:staff / n:other` 分支在第 2 行第 90 列使用了 `numbr`。第二条命令退出 `0`。两种 JSON 报告都有 `version`、`source_path`、`status` 和 `diagnostics`，读取失败时还有 `source_io_error`。被检查的文件标记为 `source`，每条错误只报告一次。

`lint` 只检查 JSON 结构和本工具支持的 ICU 语法。俄语购物车示例中缺少变量的译文仍符合语法，需用 `check` 或 `check-many` 与源文比较才能发现这个问题。

### 多份文件分别检查语法

翻译平台一次导出多个语言文件时，可以用 `lint-many` 逐份检查。每个文件都独立解析，无需指定共同源文。

```sh
moon run cmd/main -- lint-many examples/invoice/zh-broken.json examples/cart/ru-fixed.json --format json-v2
```

发票文件的格式名错误会让命令退出 `2`，购物车文件仍会检查并通过。JSON 报告的 `results` 按输入顺序保存每份文件的 `source_path`、`status`、`diagnostics` 和可选的 `source_io_error`。重复路径会重复检查。顶层 `version` 标识报告版本，`status` 为各文件状态的最大值。全部通过时退出 `0`。

## 可复现示例

| 目录 | 损坏样例 | 修复样例 | 预期报告 |
| --- | --- | --- | --- |
| `examples/notifications` | `zh-broken.json` | `zh-fixed.json` | `role:admin / n:other` 丢失 `team` |
| `examples/cart` | `ru-broken.json` | `ru-fixed.json` | 俄语 `n:few` 丢失 `cart`，源文参照为 `n:other` |
| `examples/pickup` | `zh-broken.json` | `zh-fixed.json` | 应用选项 `ready` 被改名，`other` 的 `time` 由时间格式变成日期格式 |
| `examples/locations` | `zh-broken.json` | `zh-fixed.json` | 源文中的转义占位符位于第 2 行第 39 列，译文检查位置为第 2 行第 16 列 |
| `examples/unicode` | `zh-broken.json` | `zh-fixed.json` | `渠道:邮件` 分支缺少中文变量 `客户名`。补回该变量后通过 |
| `examples/invoice` | `zh-broken.json` | `zh-fixed.json` | `role:staff / n:other` 中的 `numbr` 是错误的格式名。改为 `number` 后通过 |

每个目录的基准资源都是 `en.json`。四个命令均可在全部文件路径之前或之后指定一次 `--format text|json|json-v2`。路径中包含名为 `--format` 的文件时，写作 `./--format`。`json` 输出版本 1 报告。诊断中的 `path` 从外层分支记录到内层分支，消息内的 `position` 和 `reference_position` 按解码后的 Unicode 码点计算。自动化脚本应检查退出码或 `status`，文件读取失败时诊断数组也可能为空。

### 读取原始文件坐标

```sh
moon run cmd/main -- check examples/locations/en.json examples/locations/zh-broken.json --format json-v2
```

版本 2 的每一项有 `diagnostic`、可选的 `at` 和 `reference_at`。`at` 对应问题所在的文件，见 `diagnostic.side`。`reference_at` 对应源文。坐标从 1 起算，列按原始 JSON 的 Unicode 码点计算。`\u007b` 这样的转义定位到反斜杠，转义换行算在它所在的文件行。定位不到目标的缺失消息只给源文坐标。命令行文本也会附带文件行列。

从 0.9.0 起，新增或缺失分支在分支存在的一侧定位到分支键，选择器类型变化定位到格式名，复数偏移变化定位到显式数值。译文缺失分支或省略偏移时，定位到所在选择器的左花括号。这些坐标规则同时适用于文本和两个 JSON 版本。

| 退出码 | 含义 |
| --- | --- |
| `0` | 语法检查通过，或资源契约一致 |
| `1` | 发现消息、参数、格式或分支差异 |
| `2` | 命令参数、文件、JSON 或消息语法无效 |

使用 `check` 时，若一侧文件读取失败，`json-v2` 会给出 `status` 为 `2` 的报告，包含 `source_io_error` 或 `target_io_error`，并列出可读一侧的语法错误。文本模式向标准错误流写入读取错误，向标准输出写入可读一侧的语法诊断。为兼容旧脚本，`check --format json` 读取失败时仍只写标准错误流。命令参数错误走标准错误流。终端文本将控制字符、方向控制和 Unicode 换行显示为转义，结构化报告保留原始消息 ID。

若一侧 JSON 无效，另一侧仍可报告 ICU 消息语法错误。只有两侧 JSON 都可解析时，才比较消息契约。JSON 字符串的诊断会标出非法转义字母、错误的十六进制数字、未配对的代理项转义或原始控制字符。缺少结束引号时，优先报告此前的非法字符，否则指向文件末尾。

## 同一源资源检查多种译文

`check-many` 读取并解析源文一次，按参数顺序返回各译文的独立结果。下面的中文译文通过，俄语译文只在 `n:few` 缺少 `cart`。将 `ru-broken.json` 换成 `ru-fixed.json` 后，两份译文都通过。

```sh
moon run cmd/main -- check-many --format json examples/cart/en.json examples/cart/zh-fixed.json examples/cart/ru-broken.json
```

批量命令同样支持 `--format json-v2`。两个 JSON 版本都包含 `version`、`source_path`、`status` 和 `results`。每项结果包含 `target_path`、`status` 和 `diagnostics`。某份译文无法读取时，该项记录 `io_error` 和源文中已有的语法错误，后续译文继续检查。源文件无法读取时，报告 `source_io_error`，结果列表为空。批量退出码取最严重的结果。

四个命令都逐条序列化诊断，分块写入标准输出。批量汇总的 `status` 位于 `results` 之后。脚本可在确认收完报告后，按 JSON 字段读取状态。如果输出管道提前关闭，命令在标准错误流报告写入失败并退出 `2`。

## 比较规则与输入边界

- 输入是 UTF-8 编码的平铺 JSON 对象，键为消息 ID，值为 ICU MessageFormat 字符串。识别 BOM，拒绝重复的解码后键。CLI 每份文件上限 2 MiB，核心库上限 2,097,152 个 UTF-16 码元，每份目录最多 20,000 条消息。
- 支持普通变量、`number`、`date`、`time`，以及嵌套的 `select`、`plural`、`selectordinal`。格式名按 ASCII 大小写归一化，变量名和 `select` 键按原始码点比较。位置参数限定为 `0` 到 `32767`，精确匹配及非负 `offset:` 支持绝对值不超过 `2^53 - 1` 的整数。嵌套最多 32 层。 [语法边界](docs/design.md#支持范围与参考)
- `select` 的应用选项和复数的精确匹配值必须一致。复数类别允许随语言变化，目标独有类别与源文 `other` 比较。允许重排同一作用域内的变量并修改显示样式。跨作用域搬移变量会作为契约差异报告。
- 检查关注作用域、格式类型和分支契约。日期或数字样式的内部语法、CLDR 类别覆盖、富文本标签和渲染结果由项目使用的格式化运行时负责。同一作用域内同名选择器需要拆开或重命名，使分支对应关系明确。

## MoonBit 核心库

将模块添加为项目依赖，并在 `moon.pkg` 中导入对应包。

```moonbit
import {
  "sssssurf/moonlocale-guard" @guard,
}
```

核心 API 直接比较两个 JSON 字符串，调用方负责文件读取。

```moonbit
let findings = @guard.check(
  "{\"hello\":\"Hello {name}\"}",
  "{\"hello\":\"你好\"}",
)
// findings[0].code == "missing_argument"
```

独立检查一份资源可调用 `@guard.lint(text)`，返回带原始坐标的 `Array[LocatedDiagnostic]`。需要将输入标为译文时可传入 `as_target=true`。复用源文时，先调用 `@guard.PreparedSource::new(source)`。用 `prepared.lint()` 获取源文语法错误，再对每份译文调用 `prepared.check(target)` 或带原始坐标的 `prepared.check_located(target)`。

## 验证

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

Linux 和 Windows 的 CI 各自运行四个 MoonBit 后端。发布版 CLI 覆盖六组修复前后示例、32 个分支回归、24 个分支组合、54 个文件坐标，以及文件大小、条目数和嵌套深度上限。Unicode 对照验证 63,494 个字符。批量测试在 64 MiB Node.js 老生代堆上限下，对两种 JSON 格式分别验证 96,000 条批量诊断，并用单份 20,000 条消息的目录复验四个命令。打包验证需要 Python 3.12，从 Git 检出目录交付的 ZIP 只保留已跟踪文件，随后从该 ZIP 重建 CLI 并验证独立模块能调用公开接口。CI 还比对同一提交在两平台干净检出后生成的 ZIP 校验值。 [验收复现指南](docs/acceptance.md) · [GitHub Actions](https://github.com/sssssurf/moonlocale-guard/actions)

## 许可证与参考

核心解析器、分支比较、CLI 与示例均为本项目原创实现，使用 [Apache-2.0](LICENSE)。语法参考 [ICU Message Formatting](https://unicode-org.github.io/icu/userguide/format_parse/messages/) 和 [FormatJS ICU Syntax](https://formatjs.github.io/docs/core-concepts/icu-syntax/)。[设计说明](docs/design.md) 记录了分支匹配规则与取舍。
