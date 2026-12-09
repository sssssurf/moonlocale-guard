# MoonLocale Guard

用 MoonBit 检查 ICU MessageFormat 翻译资源。它可以在发布前定位丢失的消息、变量或选择分支，并给出译文位置和对应的源文位置。核心库可嵌入其他 MoonBit 程序，CLI 可用退出码接入 CI。

## 快速开始

安装 MoonBit 工具链和 Node.js，然后在仓库根目录运行以下命令。验证环境使用 MoonBit `1.0.0-rc1`（`moon 0.1.20261126`）和 Node.js 24。 [MoonBit 安装指南](https://www.moonbitlang.com/download/)

```sh
moon run cmd/main -- check examples/notifications/en.json examples/notifications/zh-broken.json
moon run cmd/main -- check examples/notifications/en.json examples/notifications/zh-fixed.json
```

第一条命令退出 `1`，报告管理员的复数通知分支失去了 `team`。第二条命令退出 `0`。

```text
target "notification.summary" / role:admin / n:other @42: missing_argument: Missing argument 'team' [source / role:admin / n:other @84]
```

`@42` 是译文中该分支内容的起始位置，`@84` 是源文中 `{team}` 的位置。对消息的诊断按解码后的消息计数，对目录结构的诊断按文件文本计数，均为从 1 开始的 Unicode 码点偏移。

## 三个可复现示例

| 目录 | 损坏样例 | 修复样例 | 预期报告 |
| --- | --- | --- | --- |
| `examples/notifications` | `zh-broken.json` | `zh-fixed.json` | `role:admin / n:other` 丢失 `team` |
| `examples/cart` | `ru-broken.json` | `ru-fixed.json` | 俄语 `n:few` 丢失 `cart`，源文参照为 `n:other` |
| `examples/pickup` | `zh-broken.json` | `zh-fixed.json` | 应用选项 `ready` 被改名，`other` 的 `time` 由时间格式变成日期格式 |

每个目录的基准资源都是 `en.json`。单文件命令附加 `--format json` 可获得带 `version: 1` 的报告。每条诊断提供 `code`、`side`、`location`、`path`、`reference_path` 和 `message`，并在可定位时提供 `key`、`position` 和 `reference_position`。空诊断数组表示检查通过。路径从外层分支记录到内层分支。

| 退出码 | 含义 |
| --- | --- |
| `0` | 资源契约一致 |
| `1` | 发现消息、参数、格式或分支差异 |
| `2` | 命令参数、文件、JSON 或消息语法无效 |

发现 JSON 或消息语法错误时，命令仍会按要求输出文本或结构化诊断。命令参数和文件读取错误走标准错误流。

## 同一源资源检查多种译文

`check-many` 读取并解析源文一次，按参数顺序返回各译文的独立结果。下面的中文译文通过，俄语译文只在 `n:few` 缺少 `cart`。将 `ru-broken.json` 换成 `ru-fixed.json` 后，两份译文都通过。

```sh
moon run cmd/main -- check-many --format json examples/cart/en.json examples/cart/zh-fixed.json examples/cart/ru-broken.json
```

批量 JSON 报告包含 `version`、`source_path`、`status` 和 `results`。每项结果包含 `target_path`、`status` 和 `diagnostics`。某份译文无法读取时，该项记录 `io_error`，后续译文继续检查。源文件无法读取时，报告 `source_io_error`，结果列表为空。批量命令的退出码取最严重的结果，`2` 表示输入错误，`1` 表示发现契约差异，`0` 表示全部通过。

## 比较规则与输入边界

- 输入是 UTF-8 编码的平铺 JSON 对象，键为消息 ID，值为 ICU MessageFormat 字符串。识别 BOM，拒绝重复的解码后键。CLI 每份文件上限 2 MiB，核心库上限 2,097,152 个 UTF-16 码元，每份目录最多 20,000 条消息。
- 支持普通变量、`number`、`date`、`time`，以及嵌套的 `select`、`plural`、`selectordinal`。参数和选项名称由 ASCII 字母、数字和下划线组成。支持整数精确匹配、非负整数偏移、ICU 的按需撇号转义，以及直接复数分支中的 `#`。嵌套最多 32 层。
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

同一份源文需要多次复用时，可以先调用 `@guard.PreparedSource::new(source)`，再对每份译文调用 `prepared.check(target)`。

## 验证

```sh
moon check --target js --frozen --deny-warn
moon test --target js --frozen
moon test --target wasm --frozen
moon test --target wasm-gc --frozen
moon test --target native --frozen
moon build --target js --release --frozen
node scripts/smoke.mjs
```

脚本检查三组损坏和修复样例、32 个自动生成的单分支变量缺失案例、批量报告与单文件结果的一致性，以及路径、编码和语法错误。 [验收复现指南](docs/acceptance.md) · [GitHub Actions](https://github.com/sssssurf/moonlocale-guard/actions)

## 许可证与参考

核心解析器、分支比较、CLI 与示例均为本项目原创实现，使用 [Apache-2.0](LICENSE)。语法参考 [ICU Message Formatting](https://unicode-org.github.io/icu/userguide/format_parse/messages/) 和 [FormatJS ICU Syntax](https://formatjs.github.io/docs/core-concepts/icu-syntax/)。[设计说明](docs/design.md) 记录了分支匹配规则与取舍。
