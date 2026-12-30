# `@[needs]`: what a function may touch

This attribute belongs to this fork; upstream V does not have it.

A function marked `@[needs]` may only touch what it lists. The compiler follows every
function it reaches and refuses the build at the first one that goes further.

```v ignore
@[needs] // nothing outside its arguments; printing is allowed
fn signal(bars []Bar) int { ... }

@[needs: 'clock,fs']
fn audit() { ... }
```

| Capability | What it covers |
| --- | --- |
| `fs` | files and directories, through `os` or `db` |
| `net` | `net` and `db` |
| `clock` | `time.now`, `utc`, `ticks`, `sleep`, stopwatches (calendar math is free) |
| `env` | environment variables and `os.args` |
| `proc` | starting processes |
| `rand` | random numbers |
| `ffi` | calls into C and inline assembly |
| `unsafe` | `unsafe` blocks, except `unsafe { nil }` |
| `dynamic` | calls through a function value or an interface, whose target is unknown |

The error shows the chain of calls:

```
@[needs] `strategy.signal` reaches `clock` without declaring it: strategy.signal -> strategy.probe: time.now (file:line)
```

## What it does not track

- Data already stored in globals. Constants are followed to the expression that fills them.
- What a `dynamic` call does once the capability is granted.
- Standard library modules that reach outside through their own C code, other than
  `os`, `net`, `db`, `time`, `rand` and `crypto.rand`.

`v -check` reads the source; implicit calls (`str()`, operators, iterators) are also
checked when the program is built. The tests are in `vlib/v/tests/needs_attr_test.v`
and the checker in `vlib/v/types/checker_needs.v`.
