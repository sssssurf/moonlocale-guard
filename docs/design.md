# 设计与边界

## 从文件到诊断

1. 命令行读取 UTF-8 源文和译文，核对文件类型及大小。MoonBit 核心库接收字符串，可以在没有文件系统的环境运行。
2. 资源解析器要求平铺 JSON 字符串对象，在解码后检测重复消息 ID。`PreparedSource` 保存源文的分支树和语法错误。译文保留解码文本及位置索引，比较器按消息 ID 逐条解析 ICU，比较结束即可释放该条译文的分支树。只有遇到变量或选择器时才为当前作用域分配对应的映射表。
3. 比较器按消息 ID 和选择键的字典顺序输出诊断。在同一分支内重排变量不影响结果。变量出现在兄弟分支，无法补足当前分支的缺失。
4. 解析器直接扫描字符串，分别记录用于切片的 UTF-16 偏移和用于诊断的 Unicode 码点位置。没有转义的消息可直接换算行列。含转义的消息每 128 个解码码点保存一次原始位置与累计列差。查询时从最近的记录开始，最多再扫描 127 个码点。例如 `\uD83D\uDE42` 在消息中是一个码点，在文件中占十二列，定位时指向第一处反斜杠。

若仅一侧通过 JSON 解析，报告先给出无法解析的一侧的目录错误，再按消息 ID 排列另一侧已识别的 ICU 语法错误。两侧都可解析后，才进行契约比较。JSON 字符串继续使用 MoonBit 标准解码器；仅在拒绝某个字符串时，定位器才扫描原始码点以标出具体的错误位置。

## 独立检查与分支匹配

独立检查 `lint` 只走语法检查流程。若 JSON 有误，先报告目录错误。若 JSON 有效，按消息 ID 排序，给出每条无效消息中的首个语法错误。此时没有可供比较的另一份资源，因此不会产生缺失消息、变量或分支等差异。批量比较遇到无法读取的译文时，复用已解析的源文生成语法诊断。同一批次只在首次遇到此类读取错误时收集一次源文诊断。

解析器进入分支体时记录选择器名和分支键，读到对应结束括号时移除这层记录。出现语法错误时，当前路径只包含仍在解析的分支。比如发票示例的 `one` 分支已解析完毕，错误发生在 `other` 内，因此位置为 `role:staff / n:other`。复用源文时，每次向调用方返回独立的错误路径副本。

分支键和分支内容分别记录位置。即使分支内容为空，也可以定位到键本身。精确分支的路径按数值归一化，例如 `=+01` 记为 `=1`，文件列仍指向原文中的等号。显式偏移定位到数值的首字符，包括正号，隐式零值定位到选择器开头。

| 分支或格式 | 检查规则 |
| --- | --- |
| 应用定义的 `select` 键 | 按同名键配对。删除或新增键会报告，因为应用代码根据键传值 |
| 精确匹配值，例如 `=0` | 归一化整数表示后比较，目标需保留相同的精确值 |
| 具名复数类别 | 两边共有的类别按名称配对。目标独有的类别参照源文 `other` |
| 普通变量及 `number`、`date`、`time` | 比较分支中的变量名及其格式类型。允许本地化样式变化，报告实际改变的格式位置 |
| `#` 和复数偏移 | 检查直接复数分支内的 `#`，并比较所在选择器的偏移 |

`check-many` 用 `PreparedSource` 保存一份基准解析，每个目标独立比较，按输入顺序写入结果。单文件和批量命令都保留当前译文的诊断数组，逐条生成文本或 JSON 片段。每块累计达到 32,768 个 UTF-16 码元后写出，单条较长的诊断可超过这一阈值。Node.js 输出流提示缓冲已满时，CLI 等待 `drain` 再生成下一块。批次末尾写入最严重的退出状态。目标文件读取失败会记录在该文件下，其余译文继续验证。源文件无法读取时，报告一个基准错误。 [Node.js 标准输出](https://nodejs.org/api/process.html#processstdout)

## 支持范围与参考

本版覆盖平铺 UTF-8 JSON、Unicode 参数和 `select` 键、整数精确匹配和偏移，以及普通变量和三种嵌套选择器。复数类别由项目按语言提供，工具检查分支契约。格式样式内部及最终渲染由使用者的 ICU 运行时负责。源码遵循按需撇号规则和 JSON 字符串转义。 [ICU MessageFormat 语法](https://unicode-org.github.io/icu-docs/apidoc/released/icu4j/com/ibm/icu/text/MessageFormat.html) · [ICU SelectFormat 语法](https://unicode-org.github.io/icu-docs/apidoc/released/icu4j/com/ibm/icu/text/SelectFormat.html) · [FormatJS 语法](https://formatjs.github.io/docs/core-concepts/icu-syntax/) · [RFC 8259](https://www.rfc-editor.org/rfc/rfc8259.html)

格式名按 ASCII 归一化，`NUMBER` 与 `number` 表示同一种格式。纯数字位置参数的上限为 `32767`。精确匹配值和非负偏移使用 `2^53 - 1` 的整数绝对值上限，避免两个不同的整数在使用浮点数的运行时命中同一分支。`offset:` 要求冒号紧接关键字。分支检查要求复数类别来自通用集合，拒绝重复选项和未匹配的外层右花括号。 [ICU MessagePattern](https://unicode-org.github.io/icu-docs/apidoc/released/icu4c/classicu_1_1MessagePattern.html)

变量和 `select` 键的语法采用 Unicode `Pattern_Syntax` 和 `Pattern_White_Space` 属性，额外排除 C0、C1 控制字符和方向控制字符作为名称的一部分。`Pattern_White_Space` 在 ICU 模板中可作分隔符，JSON 外层仍按 JSON 的空白规则解析。名字保留原始码点，组合字符与预组字符的不同拼写会分别检查。测试用 Node.js 的属性数据对照整个基本多文种平面内的 Unicode 标量和六个辅助平面样例。 [Unicode UAX #31](https://www.unicode.org/reports/tr31/) · [Unicode 属性数据](https://www.unicode.org/Public/17.0.0/ucd/PropList.txt)
