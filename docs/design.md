# Translation contract

A translation can retain every argument name somewhere in a message while losing the variable in the only branch where a user needs it. Checking a flat set of names misses that regression. Comparing every branch by name also rejects valid locale-specific plural structures.

The catalog reader accepts a flat JSON object of message IDs and ICU MessageFormat strings. The parser records each argument's formatter type, selector kind, branch keys and source positions. The checker compares arguments in the same branch scope and gives missing arguments the position of the target scope, with the source argument's position as a reference.

Application-defined `select` keys and exact plural matches (`=0`, `=1`) must be retained. Named plural categories may vary by locale. When a target category has no matching source category, compare it with source `other`. Compare `other` itself and record any offset changes. This policy catches loss of runtime data while supporting translated message order and language-specific plural categories.

The parser follows the documented ICU apostrophe and selector rules for the supported syntax. [ICU message formatting](https://unicode-org.github.io/icu/userguide/format_parse/messages/) · [FormatJS ICU syntax](https://formatjs.github.io/docs/core-concepts/icu-syntax/)
