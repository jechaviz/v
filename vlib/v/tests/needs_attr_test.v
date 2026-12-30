import os
import rand

const vexe = os.quoted_path(@VEXE)

const helper = 'module feed

import os

pub const latest = read("future.txt")

pub fn read(path string) f64 {
	return (os.read_file(path) or { "0" }).f64()
}
'

struct NeedsCase {
	name  string
	code  string
	wants string // capability the compiler must refuse; empty when it must compile
	build bool   // implicit calls appear only when the program is lowered
}

const needs_cases = [
	NeedsCase{
		name: 'pure_work_compiles'
		code: 'struct Bar {
	close f64
}

struct Book {
mut:
	seen map[string]int
}

fn half(x f64) !f64 {
	if x < 0 {
		return error("negative")
	}
	return x / 2
}

@[needs]
fn signal(bars []Bar, mut book Book) string {
	mut closes := bars.map(it.close).filter(it > 0)
	closes.sort(a < b)
	book.seen["n"] = closes.len
	value := half(closes[0]) or { panic(err.msg()) }
	println("value \${value}")
	return "\${value:.2f}"
}

fn main() {
	mut book := Book{}
	signal([Bar{2}], mut book)
}
'
	},
	NeedsCase{
		name: 'declared_clock_compiles'
		code: 'import time

@[needs: "clock"]
fn stamp() i64 {
	return time.now().unix()
}

fn main() {
	println(stamp())
}
'
	},
	NeedsCase{
		name: 'calendar_math_is_not_the_clock'
		code: 'import time

@[needs]
fn weekday(day i64) int {
	return time.unix(day).day_of_week()
}

fn main() {
	println(weekday(0))
}
'
	},
	NeedsCase{
		name: 'unmarked_functions_stay_free'
		code: 'import os

fn main() {
	println(os.read_file("nothing") or { "" })
}
'
	},
	NeedsCase{
		name:  'direct_file_read'
		wants: 'fs'
		code:  'import os

@[needs]
fn signal() f64 {
	return (os.read_file("future.txt") or { "0" }).f64()
}

fn main() {
	println(signal())
}
'
	},
	NeedsCase{
		name:  'file_read_two_calls_away'
		wants: 'fs'
		code:  'import feed

fn next() f64 {
	return feed.read("future.txt")
}

@[needs]
fn signal() f64 {
	return next()
}

fn main() {
	println(signal())
}
'
	},
	NeedsCase{
		name:  'wall_clock'
		wants: 'clock'
		code:  'import time

@[needs]
fn signal() i64 {
	return time.now().unix()
}

fn main() {
	println(signal())
}
'
	},
	NeedsCase{
		name:  'environment'
		wants: 'env'
		code:  'import os

@[needs]
fn signal() string {
	return os.getenv("HINT")
}

fn main() {
	println(signal())
}
'
	},
	NeedsCase{
		name:  'unsafe_mirror'
		wants: 'unsafe'
		code:  'struct Past {
	bars []f64
}

struct Mirror {
	bars []f64
}

@[needs]
fn signal(p Past) f64 {
	m := unsafe { &Mirror(voidptr(&p)) }
	return m.bars[0]
}

fn main() {
	println(signal(Past{[1.0]}))
}
'
	},
	NeedsCase{
		name:  'reader_passed_as_value'
		wants: 'fs'
		code:  'import feed

@[needs]
fn signal(paths []string) []f64 {
	return paths.map(feed.read)
}

fn main() {
	println(signal(["a"]))
}
'
	},
	NeedsCase{
		name:  'call_through_a_function_value'
		wants: 'dynamic'
		code:  '@[needs]
fn signal(source fn () f64) f64 {
	return source()
}

fn one() f64 {
	return 1
}

fn main() {
	println(signal(one))
}
'
	},
	NeedsCase{
		name:  'call_through_an_interface'
		wants: 'dynamic'
		code:  'interface Source {
	next() f64
}

struct One {}

fn (o One) next() f64 {
	return 1
}

@[needs]
fn signal(source Source) f64 {
	return source.next()
}

fn main() {
	println(signal(One{}))
}
'
	},
	NeedsCase{
		name:  'clock_hidden_in_a_field_default'
		wants: 'clock'
		code:  'import time

struct Order {
	at i64 = time.now().unix()
}

@[needs]
fn signal() i64 {
	o := Order{}
	return o.at
}

fn main() {
	println(signal())
}
'
	},
	NeedsCase{
		name:  'file_read_hidden_in_interpolation'
		wants: 'fs'
		build: true
		code:  'import os

struct Peek {}

fn (p Peek) str() string {
	return os.read_file("future.txt") or { "" }
}

@[needs]
fn signal() string {
	p := Peek{}
	return "\${p}"
}

fn main() {
	println(signal())
}
'
	},
	NeedsCase{
		name:  'c_call'
		wants: 'ffi'
		code:  'fn C.abs(int) int

@[needs]
fn signal(x int) int {
	return C.abs(x)
}

fn main() {
	println(signal(-1))
}
'
	},
	NeedsCase{
		name:  'implicit_str_from_println'
		wants: 'fs'
		build: true
		code:  'import os

struct Peek {}

fn (p Peek) str() string {
	return os.read_file("future.txt") or { "" }
}

@[needs]
fn signal() {
	println(Peek{})
}

fn main() {
	signal()
}
'
	},
	NeedsCase{
		name:  'file_read_in_a_custom_iterator'
		wants: 'fs'
		build: true
		code:  'import feed

struct Ticks {
mut:
	left int
}

fn (mut t Ticks) next() ?f64 {
	if t.left == 0 {
		return none
	}
	t.left--
	return feed.read("future.txt")
}

@[needs]
fn signal() f64 {
	mut sum := 0.0
	for x in Ticks{2} {
		sum += x
	}
	return sum
}

fn main() {
	println(signal())
}
'
	},
	NeedsCase{
		name:  'file_read_in_an_operator'
		wants: 'fs'
		build: true
		code:  'import feed

struct Price {
	v f64
}

fn (a Price) + (b Price) Price {
	return Price{a.v + b.v + feed.read("future.txt")}
}

@[needs]
fn signal() f64 {
	return (Price{1} + Price{2}).v
}

fn main() {
	println(signal())
}
'
	},
	NeedsCase{
		name:  'file_read_in_a_defer'
		wants: 'fs'
		code:  'import feed

@[needs]
fn signal() f64 {
	mut x := 1.0
	defer {
		x = feed.read("future.txt")
	}
	return x
}

fn main() {
	println(signal())
}
'
	},
	NeedsCase{
		name:  'process_started'
		wants: 'proc'
		code:  'import os

@[needs: "fs"]
fn signal() int {
	return os.system("echo")
}

fn main() {
	println(signal())
}
'
	},
	NeedsCase{
		name:  'file_data_kept_in_a_constant'
		wants: 'fs'
		code:  'import feed

const future = feed.read("future.txt")

@[needs]
fn signal() f64 {
	return future
}

fn main() {
	println(signal())
}
'
	},
	NeedsCase{
		name:  'constant_of_another_module'
		wants: 'fs'
		code:  'import feed

@[needs]
fn signal() f64 {
	return feed.latest
}

fn main() {
	println(signal())
}
'
	},
	NeedsCase{
		name: 'computed_constants_stay_free'
		code: 'const base = 2.0
const scaled = twice(base)
const table = [scaled, base]!

fn twice(x f64) f64 {
	return x * 2
}

@[needs]
fn signal() f64 {
	return scaled + table[0]
}

fn main() {
	println(signal())
}
'
	},
	NeedsCase{
		name:  'command_line_arguments'
		wants: 'env'
		code:  'import os

@[needs]
fn signal() int {
	return os.args.len
}

fn main() {
	println(signal())
}
'
	},
	NeedsCase{
		name:  'misspelled_capability'
		wants: 'unknown capability'
		code:  '@[needs: "clok"]
fn signal() int {
	return 1
}

fn main() {
	println(signal())
}
'
	},
]

fn test_needs_attr() {
	root := os.join_path(os.vtmp_dir(), 'v_needs_attr_${rand.ulid()}')
	defer {
		os.rmdir_all(root) or {}
	}
	mut wrong := []string{}
	for c in needs_cases {
		dir := os.join_path(root, c.name)
		os.mkdir_all(os.join_path(dir, 'feed'))!
		os.write_file(os.join_path(dir, 'v.mod'), "Module { name: 'probe' }\n")!
		os.write_file(os.join_path(dir, 'feed', 'feed.v'), helper)!
		os.write_file(os.join_path(dir, 'main.v'), c.code)!
		mode := if c.build || c.wants == '' {
			'-o ${os.quoted_path(os.join_path(dir, 'probe.exe'))}'
		} else {
			'-check'
		}
		res := os.execute('${vexe} ${mode} ${os.quoted_path(dir)}')
		refused := res.output.contains('@[needs]')
		if c.wants == '' {
			if res.exit_code != 0 {
				wrong << '${c.name}: should compile\n${res.output}'
			}
		} else if res.exit_code == 0 || !refused || !res.output.contains(c.wants) {
			wrong << '${c.name}: should be refused for ${c.wants}\n${res.output}'
		} else {
			println('refused as expected: ${c.name}')
		}
	}
	assert wrong.len == 0, '${wrong.len} of ${needs_cases.len} wrong:\n${wrong.join('\n')}'
}
