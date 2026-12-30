module types

import v.flat

// `@[needs]` (fork): a function declares which outside things it may touch. Everything
// it reaches, directly or through other functions, has to stay inside that list.
//   @[needs]                touches nothing outside its arguments (printing is allowed)
//   @[needs: 'clock,fs']    may also read the clock and use the file system
// Constants are followed to the expression that fills them; globals are not tracked.

const needs_capabilities = ['fs', 'net', 'clock', 'env', 'proc', 'rand', 'ffi', 'unsafe', 'dynamic']
// Capabilities read from the source text only: lowering adds its own unsafe and C code.
const needs_source_capabilities = ['ffi', 'unsafe', 'dynamic']

const needs_env_functions = ['getenv', 'getenv_opt', 'setenv', 'unsetenv', 'environ',
	'startup_arguments']
const needs_proc_functions = ['execute', 'execute_or_exit', 'execute_or_panic', 'execute_opt',
	'exec', 'exec_opt', 'system', 'execvp', 'execve', 'fork', 'new_process']
const needs_pure_os_functions = ['join_path', 'join_path_single', 'base', 'dir', 'file_name', 'file_ext',
	'norm_path', 'split_path', 'quoted_path', 'split_args', 'exit']
const needs_clock_functions = ['now', 'utc', 'ticks', 'sleep', 'new_stopwatch', 'since', 'sys_mono_now']

struct NeedsScan {
mut:
	index    NoAllocScan // reuses the declaration index and lookup of @[noalloc]
	root     NoAllocFunction
	allowed  []string
	visited  map[int]bool
	reported map[string]bool
	consts   map[string]flat.NodeId // `module.name` of every constant
}

struct NeedsSite {
	decl   NoAllocFunction
	chain  []string
	anchor flat.NodeId
	locals map[string]u32
	user   bool // source outside the standard library
}

// has_needs_contracts reports whether any declaration carries `@[needs]`.
pub fn (tc &TypeChecker) has_needs_contracts() bool {
	for index, _ in tc.declaration_attributes {
		if tc.declaration_has_attribute(flat.NodeId(index), 'needs') {
			return true
		}
	}
	return false
}

// check_needs_contracts walks every `@[needs]` function and what it calls. It runs on
// the source tree and again after lowering, which exposes implicit calls.
pub fn (mut tc TypeChecker) check_needs_contracts(lowered bool) {
	if !tc.has_needs_contracts() {
		return
	}
	mut roots := map[string][]string{}
	for index, attributes in tc.declaration_attributes {
		if !tc.declaration_has_attribute(flat.NodeId(index), 'needs') {
			continue
		}
		node := tc.a.nodes[index]
		if node.kind != .fn_decl && !(lowered && node.kind == .empty) {
			tc.record_transform_error(flat.NodeId(index), node.pos,
				'@[needs] is only supported on V function declarations')
			continue
		}
		mut allowed := []string{}
		for attribute in attributes {
			if attribute.all_before(':').trim_space() != 'needs' || !attribute.contains(':') {
				continue
			}
			for item in attribute.all_after(':').trim_space().trim('\'"').split(',') {
				capability := item.trim_space()
				if capability in needs_capabilities {
					allowed << capability
				} else if capability != '' {
					tc.record_transform_error(flat.NodeId(index), node.pos,
						'@[needs] has the unknown capability `${capability}`; use ${needs_capabilities.join(', ')}')
				}
			}
		}
		roots[noalloc_position_key(node)] = allowed
	}
	mut scan := NeedsScan{
		index: NoAllocScan{
			tc:      &tc
			lowered: lowered
		}
	}
	scan.index_constants()
	for decl in scan.index.index_functions() {
		node := tc.a.node(decl.id)
		key := noalloc_position_key(*node)
		if key !in roots {
			continue
		}
		scan.root = decl
		scan.allowed = roots[key]
		scan.visited.clear()
		scan.walk_function(decl, [decl.name], flat.empty_node)
	}
}

// library_path gives the path of a declaration inside the standard library, or ''.
fn (s &NeedsScan) library_path(node flat.Node) string {
	file := s.index.tc.a.source_files[node.pos.id] or { return '' }
	name := file.name.replace('\\', '/')
	root := s.index.tc.compiler_vroot.replace('\\', '/').trim_right('/')
	prefix := if root == '' { '/vlib/' } else { '${root}/vlib/' }
	at := name.to_lower().index(prefix.to_lower()) or { return '' }
	return name[at + prefix.len..]
}

fn (mut s NeedsScan) walk_function(decl NoAllocFunction, chain []string, anchor flat.NodeId) {
	if s.visited[int(decl.id)] {
		return
	}
	s.visited[int(decl.id)] = true
	node := s.index.tc.a.node(decl.id)
	old_module := s.index.tc.cur_module
	old_file := s.index.tc.cur_file
	s.index.tc.cur_module = decl.module
	if file := s.index.tc.a.source_files[node.pos.id] {
		s.index.tc.cur_file = file.name
	}
	defer {
		s.index.tc.cur_module = old_module
		s.index.tc.cur_file = old_file
	}
	mut locals := map[string]u32{}
	for i in 0 .. node.children_count {
		child := s.index.tc.a.child_node(node, i)
		if child.kind == .param {
			locals[child.value] = child.typ
		}
	}
	for i in 0 .. node.children_count {
		if s.index.tc.a.child_node(node, i).kind != .param {
			s.index.collect_locals(s.index.tc.a.child(node, i), mut locals)
		}
	}
	site := NeedsSite{
		decl:   decl
		chain:  chain
		anchor: anchor
		locals: locals
		user:   s.library_path(node) == ''
	}
	for i in 0 .. node.children_count {
		if s.index.tc.a.child_node(node, i).kind != .param {
			s.walk(s.index.tc.a.child(node, i), site, false)
		}
	}
}

fn (mut s NeedsScan) walk(id flat.NodeId, site NeedsSite, callee_position bool) {
	if !s.index.tc.valid_node_id(id) {
		return
	}
	node := s.index.tc.a.node(id)
	match node.kind {
		.block {
			// `unsafe { nil }` only spells a null reference.
			if site.user && node.value == 'unsafe' && !(node.children_count == 1
				&& s.only_nil(s.index.tc.a.child(node, 0))) {
				s.use('unsafe', 'unsafe block', id, site)
			}
		}
		.asm_stmt {
			if site.user {
				s.use('ffi', 'inline assembly', id, site)
			}
		}
		.sql_expr {
			s.use('fs', 'sql query', id, site)
			s.use('net', 'sql query', id, site)
		}
		.struct_init {
			s.walk_defaults(id, *node, site)
		}
		.call {
			s.walk_call(id, *node, site)
		}
		.ident, .selector {
			// A function mentioned as a value may be called by whoever receives it.
			if !callee_position && !(node.kind == .ident && node.value in site.locals) {
				if name := s.index.tc.resolved_fn_value_name(id) {
					s.follow(name, id, site)
				} else {
					s.follow_const(id, node, site)
				}
			}
		}
		else {}
	}
	for i in 0 .. node.children_count {
		s.walk(s.index.tc.a.child(node, i), site, node.kind == .call && i == 0)
	}
}

fn (s &NeedsScan) only_nil(id flat.NodeId) bool {
	node := s.index.tc.a.node(id)
	if node.kind == .expr_stmt && node.children_count == 1 {
		return s.only_nil(s.index.tc.a.child(node, 0))
	}
	return node.kind == .nil_literal
}

fn (mut s NeedsScan) walk_call(id flat.NodeId, node flat.Node, site NeedsSite) {
	if node.children_count == 0 {
		return
	}
	name := s.index.tc.resolved_call_name(id) or { s.index.tc.call_display_name(node) }
	if site.user && s.indirect_call(node, site) {
		s.use('dynamic', 'call through a function value or interface (`${name}`)', id, site)
		return
	}
	s.follow(name, id, site)
}

// indirect_call reports a target that is only known when the program runs.
fn (s &NeedsScan) indirect_call(node flat.Node, site NeedsSite) bool {
	callee := s.index.tc.a.child_node(&node, 0)
	if callee.kind == .call {
		return true
	}
	if callee.kind in [.ident, .index, .paren, .prefix] {
		mut base := callee
		for base.children_count > 0 && base.kind in [.index, .paren, .prefix] {
			base = s.index.tc.a.child_node(base, 0)
		}
		return base.kind == .ident && base.value in site.locals
	}
	if callee.kind != .selector || callee.children_count == 0 {
		return false
	}
	typ := s.index.type_name(s.index.tc.a.child(callee, 0), site.locals)
	receiver := unalias_type(unwrap_pointer(s.index.tc.parse_type(typ)))
	if receiver is Interface {
		return receiver.name() !in ['IError', 'builtin.IError']
	}
	if receiver is Struct {
		for field in s.index.tc.struct_fields_for_type(receiver.source_type_id()) {
			if field.name == callee.value && unalias_type(field.typ) is FnType {
				return true
			}
		}
	}
	return false
}

// follow enters the function called `name`, stopping where the standard library
// reaches outside the program.
fn (mut s NeedsScan) follow(name string, id flat.NodeId, site NeedsSite) {
	if site.user && name.starts_with('C.') {
		s.use('ffi', name, id, site)
		return
	}
	target := s.index.function(name, site.decl.module) or { return }
	node := s.index.tc.a.node(target.id)
	if noalloc_foreign(*node) {
		if site.user {
			s.use('ffi', target.name, id, site)
		}
		return
	}
	path := s.library_path(*node)
	if path != '' {
		short := target.name.all_after_last('.')
		if path.starts_with('crypto/rand/') {
			s.use('rand', target.name, id, site)
			return
		}
		match path.all_before('/') {
			'builtin', 'sync', 'strings', 'math' {
				return
			}
			'os' {
				if target.name.contains('Process.') || short in needs_proc_functions {
					s.use('proc', target.name, id, site)
				} else if short in needs_env_functions {
					s.use('env', target.name, id, site)
				} else if short !in needs_pure_os_functions {
					s.use('fs', target.name, id, site)
				}
				return
			}
			'net' {
				s.use('net', target.name, id, site)
				return
			}
			'db' {
				s.use('fs', target.name, id, site)
				s.use('net', target.name, id, site)
				return
			}
			'time' {
				if short in needs_clock_functions || target.name.contains('StopWatch.') {
					s.use('clock', target.name, id, site)
				}
				return
			}
			'rand' {
				s.use('rand', target.name, id, site)
				return
			}
			else {}
		}
	}
	mut chain := site.chain.clone()
	chain << target.name
	first := if s.index.tc.valid_node_id(site.anchor) { site.anchor } else { id }
	s.walk_function(target, chain, first)
}

// walk_defaults checks the field defaults that a struct literal evaluates.
fn (mut s NeedsScan) walk_defaults(id flat.NodeId, node flat.Node, site NeedsSite) {
	typ := unalias_type(s.index.tc.parse_type(s.index.type_name(id, site.locals)))
	if typ !is Struct {
		return
	}
	declaration := s.index.tc.source_struct_decl_for_name(typ.source_type_id()) or { return }
	mut initialized := []string{}
	for i in 0 .. node.children_count {
		field := s.index.tc.a.child_node(&node, i)
		if field.kind == .field_init && field.value != '' {
			initialized << field.value
		}
	}
	inner := NeedsSite{
		...site
		user: s.library_path(declaration) == ''
	}
	for i in 0 .. declaration.children_count {
		field := s.index.tc.a.child_node(&declaration, i)
		if field.kind == .field_decl && field.value !in initialized && field.children_count > 0 {
			s.walk(s.index.tc.a.child(field, 0), inner, false)
		}
	}
}

fn (mut s NeedsScan) use(capability string, reason string, id flat.NodeId, site NeedsSite) {
	if capability in s.allowed || (s.index.lowered && capability in needs_source_capabilities) {
		return
	}
	key := '${s.root.id}:${capability}:${reason}'
	if s.reported[key] || !s.index.tc.valid_node_id(id) {
		return
	}
	s.reported[key] = true
	position := s.index.tc.node_position_string(id)
	at := if s.index.tc.valid_node_id(site.anchor) { site.anchor } else { id }
	s.index.tc.record_transform_error(at, s.index.tc.a.node(at).pos,
		'@[needs] `${s.root.name}` reaches `${capability}` without declaring it: ${site.chain.join(' -> ')}: ${reason} (${position})')
}

fn (mut s NeedsScan) index_constants() {
	for index, node in s.index.tc.a.nodes {
		if node.kind != .const_field {
			continue
		}
		file := s.index.tc.a.source_files[node.pos.id] or { continue }
		module_name := s.index.tc.file_modules[file.name] or { 'main' }
		name := node.value.all_after_last('.')
		s.consts['${module_name}.${name}'] = flat.NodeId(index)
		s.consts['${module_name.all_after_last('.')}.${name}'] = flat.NodeId(index)
	}
}

// follow_const checks the expression that fills a constant: reading it hands the
// function whatever that expression reached for when the program started.
fn (mut s NeedsScan) follow_const(id flat.NodeId, node flat.Node, site NeedsSite) {
	mut key := ''
	if node.kind == .ident {
		key = if node.value.contains('.') {
			node.value
		} else {
			'${site.decl.module}.${node.value}'
		}
	} else if node.kind == .selector && node.children_count > 0 {
		base := s.index.tc.a.child_node(&node, 0)
		if base.kind != .ident || base.value in site.locals {
			return
		}
		key = '${base.value}.${node.value}'
	}
	field_id := s.consts[key] or { return }
	if s.visited[int(field_id)] {
		return
	}
	s.visited[int(field_id)] = true
	field := s.index.tc.a.node(field_id)
	file := s.index.tc.a.source_files[field.pos.id] or { return }
	old_module := s.index.tc.cur_module
	old_file := s.index.tc.cur_file
	module_name := s.index.tc.file_modules[file.name] or { 'main' }
	s.index.tc.cur_module = module_name
	s.index.tc.cur_file = file.name
	defer {
		s.index.tc.cur_module = old_module
		s.index.tc.cur_file = old_file
	}
	mut chain := site.chain.clone()
	chain << 'const ${key}'
	inner := NeedsSite{
		decl:   NoAllocFunction{
			module: module_name
		}
		chain:  chain
		anchor: if s.index.tc.valid_node_id(site.anchor) { site.anchor } else { id }
		user:   s.library_path(*field) == ''
	}
	for i in 0 .. field.children_count {
		s.walk(s.index.tc.a.child(field, i), inner, false)
	}
}
