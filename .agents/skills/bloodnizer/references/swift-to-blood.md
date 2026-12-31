# Swift to Blood

**T**: a test in `examples/rules` or `examples/loan_schedule`. **R**: a case in `examples/refused.txt`.
**D**: read in Blood's manual, not tried here. Without a mark: advice.

## At a glance

| Swift | Blood | |
|---|---|---|
| `let a = 1`, `var a = 1` | `let a: u64 = 1` for both. There is no `mut` or `var` | R |
| `if let n = x { }` | `if x is .Some(n) { }` | R |
| `guard let n = x else { return 0 }` | `let .Some(n) = x else { return 0 }` | T |
| `x ?? 0` | `x ?? 0`. In a comparison: `(x ?? 0) == 1` | T |
| `a?.b` | `match` or `let ... else`. `a?` leaves the function | |
| `c ? a : b` | `if c { a } else { b }` | R |
| `case 0...4:` | `n if n <= 4 =>` | R |
| `throws(E)`, `throw E.x` | `fails { E }`, `fail E.X` | T |
| `try f()` | `f()?` | R |
| `do { } catch { }` | `f() catch { E.X => 0 }`, or `try { f()? } catch { }` | T |
| `try? f()` | `let r: Option<T> = try f()`. Only for one kind of "no answer" | T |
| `f(amount: 1)` | `f(1)`. For several of one type, pass a struct | R |
| `func f(_ v: inout [Int])`, `f(&v)` | `fn f(mut v: Vec<i64>)`, `f(mut v)` | T, R |
| two functions `f` with other types | two names | R |
| `struct`, `enum` with values | the same words. `@derive(Copy, Eq)` | T |
| `enum Kind: String` | an enum, a `parse` and a function for the word | T |
| `[T]`, `[K: V]` | `Vec<T>`, `Map<K, V>` | T |
| `items[i]`, `Int` | `items[i]`, and `i` is a `u64` | R |
| `items.count`, `items.first` | `items.len()`, `items.get_view(0)` | D |
| `"\(a) b"`, `a + b` | `"$a b"`, `"$a$b"` | R |
| `static let limit = 5` | `const LIMIT: u64 = 5`. No global variables | R |
| `private` | `priv` | |
| `defer { }` | `defer { }`, last one first | |
| `outer: for` | a function of its own, with `return` | R |
| `/* */` | `//` | R |

A struct is a value in both languages. In Blood one with a `Vec` or text in it is *moved* when you pass it on with
`move`; the compiler refuses to use it afterwards (R). Write `.clone()` where Swift would have copied.

## Points to watch

`port_plan.py` puts these names in brackets.

### 30-digit money

`PrecisionDecimal` keeps every digit it is given and rounds results to 30, half to even. `ExactInteger` has no limit.
Blood's `decimal` has 28 places, a largest value of about 7.9e28, half to even, and no negative zero (T). It rounds
what does not fit without a word (T).

Of the recorded `roundToCents` answers it gave 546 of 565. The rest have more than 28 digits, or are the empty text,
which Vision reads as 0. So `decimal` is enough for amounts, rates and prices of ordinary size, and not for a general
replacement of `PrecisionDecimal`. In particular:

- read stored text with `parse_exact`, so that a longer number is a failure and not another number;
- results of `/` and `*` have fewer digits than in Swift. When they are stored or shown unrounded, the answers differ.
  Then port `PrecisionDecimal` itself, on the package `uint` or on lists of digits;
- `"-0.00"` becomes `"0.00"`. Vision keeps the sign in `toFixed`.

### Decimal

Foundation's type, 38 digits. Same choices as above. `Decimal.from_f64` and Swift's `Decimal(double)` need not agree:
go through text.

### double

`+ - * /` and `sqrt` are the same in both. What differs is text and rounding:

- never write a double with `"$x"` or a derived `Json` into something stored or compared as text. `js_number_text`
  in the example gave the same text as Swift for 4,000 doubles;
- `std.f64.round` goes away from zero at .5, as Swift's `.rounded()` (T). JavaScript's `Math.round` goes up;
- keep the order of a sum. Another order gives another last digit;
- `std.f64.max` skips NaN (T). Check for NaN where Swift does.

### whole numbers

Swift's `Int` is `i64`. Positions and lengths are `u64` (R). Overflow of `+ - *` stops the program in both.

- **`x.to_i64()` and all other conversions cut off, wrap or saturate without a word** (T). Swift's `Int(x)` stops,
  and `Int(exactly:)` gives `nil`. Compare with the limits before you convert, also before a refined type:
  257 as a `u8` is day 1.
- `-7 / 2` is -3 and `-7 % 2` is -1, as in Swift (T). For the floor there are `div_floor` and `rem_floor` (T).
- `a - b` on `u64` stops the program when `b` is larger. Subtract on `i64`.

### math library

`pow`, `exp`, `log` come from another library than on the Mac and may differ in the last digit. The loan schedule
rounds to cents and had no difference on Linux. For the forecast expect differences within the limits of its test, and
compare on a Mac, because the recorded numbers and the app come from there.

### dates

`std.time.Date` is a calendar day. `add_months` keeps to the last day of a short month, and `parse_date` takes
`YYYY-MM-DD` only (T). The standard library has fixed offsets only. The package
`time` reads zones by name from `/usr/share/zoneinfo` (D). `zoneInstant`, `zoneParts` and `startOfDay` in
`foundations.jsonl` would show whether it agrees with Vision. Today is a value that the caller passes in,
never the clock. Vision also has JavaScript's rule that years 0 to 99 mean 1900 to 1999.

### characters

Swift counts what a reader sees, Blood counts bytes. `"é".len()` is 2 (T).

- `for c in text.chars()` gives Unicode scalars as `u32`, `text.byte(i)` one byte, `text[a..b]` a part by byte positions,
  and stops the program inside a letter. `std.text.grapheme_count` counts as Swift does (T).
- `"é"` in one and in two parts are equal in Swift and different in Blood (T). Names from banks and files can have
  both. Decide where to normalise, or keep the comparison in Swift.
- `trim()` removes ASCII spaces only (T). Use `js_trim` where Swift uses `TextWhitespace.trim`.
- `std.text.lower` and `ascii_lower_str` are different functions. Look at which one the Swift code means.

### text order

`sort()` on text goes by bytes (T), which is Swift's `<` for ordinary text. `sort_by` keeps the order of equals (T).
`localizedStandardCompare` and other orders for people have no equivalent in the standard library. Keep them in Swift.

### dictionary order

Swift's order is different in every run, so correct Swift code sorts first or does not care. Blood's `Map` keeps the
order in which keys came, *until one is removed*: then the last key takes its place (T). `std.OrderedMap` keeps it always
(T). `WireObject` has an order of its own: keys that are whole numbers first, ascending, then the others as they came.

### any P

Blood has no value of "any type that does P" (R). Three replacements:

- the caller chooses once, as with a store, a clock or a price source: a `service`, `needs { Rates }` on the
  function, and `provide { Rates.Fixed } { ... }` in a test (T). This fits most of Vision's service protocols;
- a closed set of types: an enum with one case per type, and a `match`;
- one type per call: a `trait` and `fn f<T: Priced>(x: T)` (T).

### associated type

A `trait` or a generic function. Often the Swift protocol has one or two types, and an enum is shorter.

### class

There is no `class` and no shared object that changes. In calculations a class is mostly a value that is built up:
use a struct and `mut`. Screen models (`@Observable`) are not ported before the screens.

### stored closure

A function in a field or a list cannot remember values (R). Store the values in a struct, or an enum with the choices, and
call a function with it. A closure that is only called, as in `map` or `sort_by`, may use and change what is around
it (T).

### async

Take the waiting out of the piece: Swift fetches, Blood calculates. Blood has tasks and scopes (`blood guide concurrency`),
not tried here.

### lock

A cache behind a `Mutex` mostly belongs to the caller. Leave it in Swift and port what fills it.

### SQLite

Vision's data stays in the system SQLite, behind `sqlite3_*`. Blood's own package `bsqlite` is another database engine and
lacks `WITH RECURSIVE`. A trial called the system SQLite from Blood and defined `dec_sum` there, with exact sums over
100,000 rows. It needs `std.Unsafe` and `extern service`. For the first stages, keep the SQL in Swift and pass rows in.

### Regex

The package `regex` is not tried here. Its rules are not Swift's: test every pattern on the texts of the Swift tests.
For short patterns, such as a day or a currency, compare bytes, as `is_day_shape` does in the example.

### network

Stays in Swift, with Vision's network policy.

### crypto

Stays in Swift with CryptoKit. The README of 0.0.28 calls Blood's own encryption and TLS unaudited and not for
production. The package `crypto.awslc` wraps the audited AWS-LC library. The guide of 0.0.28 calls it early, and the
README on Blood's main branch (2026-12-31) recommends it for real use; the wrapper itself is not audited. Backups have to stay
readable (`.visionbak`), so this is a decision for the owner.

### files

`needs { std.sys.Fs }`. A calculation gets the content, not the path.

### Codable

`@derive(std.Json)` keeps the names of the fields, writes a missing value as `null` and 1 as `1.0`, takes unknown keys, and
reads a missing key as `None` (T). Swift leaves `nil` out. An enum is written with its Blood name, `TwoWeeks`, never with
the Swift `rawValue`: write a `parse` and a word function. For values of any shape use `std.json.Value`. It keeps the text of
a number, so `1.10` and `1.1` are different texts and the same `as_f64()` (T).

### operator

Own types have no `+` or `<` (R). `Decimal` has `checked_add`, `checked_mul` and so on. For own types write a function
with a name.

### subscript

A function, `table.of(region)`.
