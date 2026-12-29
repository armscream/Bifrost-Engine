#+build windows

package Engine

import "core:sys/windows"

@(private)
CRASH_MAIN_THREAD: windows.DWORD

@(private = "file")
LoadLibrary_Proc :: #type proc "system" (name: cstring) -> windows.HMODULE

@(private = "file")
Dbg_StackWalk64 :: #type proc "system" (
	machine: u32,
	hProcess: windows.HANDLE,
	hThread: windows.HANDLE,
	stack_frame: rawptr,
	ctx_record: rawptr,
	read_mem: rawptr,
	fta: rawptr,
	gmb: rawptr,
	translate: rawptr,
) -> windows.BOOL

@(private = "file")
Dbg_SymFunctionTableAccess64 :: #type proc "system" (hProcess: windows.HANDLE, addr: u64) -> rawptr
@(private = "file")
Dbg_SymGetModuleBase64 :: #type proc "system" (hProcess: windows.HANDLE, addr: u64) -> u64
@(private = "file")
Dbg_SymInitialize :: #type proc "system" (hProcess: windows.HANDLE, search: cstring, invade: windows.BOOL) -> windows.BOOL

@(private = "file")
CRASH_DBG_LOADED: bool
@(private = "file")
CRASH_STACKWALK: Dbg_StackWalk64
@(private = "file")
CRASH_FTA: Dbg_SymFunctionTableAccess64
@(private = "file")
CRASH_GMB: Dbg_SymGetModuleBase64

@(private = "file")
crash_dbghelp_load :: proc "contextless" () -> bool {
	if CRASH_DBG_LOADED do return CRASH_STACKWALK != nil
	CRASH_DBG_LOADED = true
	k32 := windows.GetModuleHandleA("kernel32.dll")
	if k32 == nil do return false
	load_lib := cast(LoadLibrary_Proc)windows.GetProcAddress(k32, "LoadLibraryA")
	if load_lib == nil do return false
	dbg := load_lib("dbghelp.dll")
	if dbg == nil do return false
	CRASH_STACKWALK = cast(Dbg_StackWalk64)windows.GetProcAddress(dbg, "StackWalk64")
	CRASH_FTA = cast(Dbg_SymFunctionTableAccess64)windows.GetProcAddress(dbg, "SymFunctionTableAccess64")
	CRASH_GMB = cast(Dbg_SymGetModuleBase64)windows.GetProcAddress(dbg, "SymGetModuleBase64")
	sym_init := cast(Dbg_SymInitialize)windows.GetProcAddress(dbg, "SymInitialize")
	if sym_init != nil {
		_ = sym_init(windows.GetCurrentProcess(), nil, true)
	}
	return CRASH_STACKWALK != nil && CRASH_FTA != nil && CRASH_GMB != nil
}

NtQueryInformationThread_Proc :: #type proc "system" (
	ThreadHandle:            windows.HANDLE,
	ThreadInformationClass:  u32,
	ThreadInformation:       rawptr,
	ThreadInformationLength: u32,
	ReturnLength:            ^u32,
) -> i32

@(private = "file")
crash_thread_start_address :: proc "contextless" (tid: u32) -> u64 {
	ntdll := windows.GetModuleHandleA("ntdll.dll")
	if ntdll == nil do return 0
	p := windows.GetProcAddress(ntdll, "NtQueryInformationThread")
	if p == nil do return 0
	f := cast(NtQueryInformationThread_Proc)p
	th := windows.OpenThread(0x1F03FF, false, tid)
	if th == nil do return 0
	defer windows.CloseHandle(th)
	start: u64
	status := f(th, 9, &start, size_of(start), nil)
	if status != 0 do return 0
	return start
}

@(private)
engine_crash_install :: proc() {
	CRASH_MAIN_THREAD = windows.GetCurrentThreadId()
	_ = windows.SetUnhandledExceptionFilter(engine_crash_filter)
}

@(private)
engine_crash_filter :: proc "system" (info: ^windows.EXCEPTION_POINTERS) -> windows.LONG {
	buf: [2048]u8
	n := crash_append(buf[:], 0, "[crash] unhandled exception")

	if info != nil && info.ExceptionRecord != nil {
		n = crash_append(buf[:], n, " code=0x")
		n = crash_append_hex32(buf[:], n, info.ExceptionRecord.ExceptionCode)
		n = crash_append(buf[:], n, " address=0x")
		n = crash_append_hexptr(buf[:], n, info.ExceptionRecord.ExceptionAddress)
		n = crash_append(buf[:], n, " in ")
		n = crash_append_module(buf[:], n, u64(uintptr(info.ExceptionRecord.ExceptionAddress)))
		if info.ExceptionRecord.NumberParameters >= 2 {
			n = crash_append(buf[:], n, " access=")
			n = crash_append_dec32(buf[:], n, u32(uintptr(info.ExceptionRecord.ExceptionInformation[0])))
			n = crash_append(buf[:], n, " fault=0x")
			n = crash_append_hexptr(buf[:], n, info.ExceptionRecord.ExceptionInformation[1])
		}
		n = crash_append(buf[:], n, " tid=")
		n = crash_append_dec32(buf[:], n, windows.GetCurrentThreadId())
		n = crash_append(buf[:], n, " main_tid=")
		n = crash_append_dec32(buf[:], n, CRASH_MAIN_THREAD)
		tid := windows.GetCurrentThreadId()
		start := crash_thread_start_address(tid)
		if start != 0 {
			n = crash_append(buf[:], n, " start=0x")
			n = crash_append_hexptr(buf[:], n, rawptr(uintptr(start)))
			n = crash_append(buf[:], n, " in ")
			n = crash_append_module(buf[:], n, start)
		}
	}
	n = crash_append(buf[:], n, "\n")
	crash_write(buf[:], n)

	if info != nil && info.ContextRecord != nil {
		ctx := info.ContextRecord
		n = crash_append(buf[:], 0, "[crash] rip=0x")
		n = crash_append_hexptr(buf[:], n, rawptr(uintptr(ctx.Rip)))
		n = crash_append(buf[:], n, " in ")
		n = crash_append_module(buf[:], n, ctx.Rip)
		n = crash_append(buf[:], n, "\n[crash] regs rax=0x")
		n = crash_append_hexptr(buf[:], n, rawptr(uintptr(ctx.Rax)))
		n = crash_append(buf[:], n, " rcx=0x")
		n = crash_append_hexptr(buf[:], n, rawptr(uintptr(ctx.Rcx)))
		n = crash_append(buf[:], n, " rdx=0x")
		n = crash_append_hexptr(buf[:], n, rawptr(uintptr(ctx.Rdx)))
		n = crash_append(buf[:], n, " rdi=0x")
		n = crash_append_hexptr(buf[:], n, rawptr(uintptr(ctx.Rdi)))
		n = crash_append(buf[:], n, " rsi=0x")
		n = crash_append_hexptr(buf[:], n, rawptr(uintptr(ctx.Rsi)))
		n = crash_append(buf[:], n, " r12=0x")
		n = crash_append_hexptr(buf[:], n, rawptr(uintptr(ctx.R12)))
		n = crash_append(buf[:], n, " r13=0x")
		n = crash_append_hexptr(buf[:], n, rawptr(uintptr(ctx.R13)))
		n = crash_append(buf[:], n, " r15=0x")
		n = crash_append_hexptr(buf[:], n, rawptr(uintptr(ctx.R15)))
		n = crash_append(buf[:], n, " rbp=0x")
		n = crash_append_hexptr(buf[:], n, rawptr(uintptr(ctx.Rbp)))
		n = crash_append(buf[:], n, " rsp=0x")
		n = crash_append_hexptr(buf[:], n, rawptr(uintptr(ctx.Rsp)))
		n = crash_append(buf[:], n, "\n[crash] stack:")
		stack := cast([^]u64)uintptr(ctx.Rsp)
		if stack != nil {
			for i in 0 ..< 12 {
				addr := stack[i]
				if addr == 0 do break
				n = crash_append(buf[:], n, " ")
				n = crash_append_hexptr(buf[:], n, rawptr(uintptr(addr)))
				n = crash_append(buf[:], n, "(")
				n = crash_append_module(buf[:], n, addr)
				n = crash_append(buf[:], n, ")")
				if n > len(buf) - 128 do break
			}
		}
		n = crash_append(buf[:], n, "\n")
		crash_write(buf[:], n)

		// dbghelp stack walk of the faulting thread (module+offset per frame).
		if crash_dbghelp_load() {
			walk_ctx := ctx^
			frame: [1024]u8
			(cast(^u64)(&frame[0]))^ = walk_ctx.Rip
			(cast(^u32)(&frame[12]))^ = 3
			(cast(^u64)(&frame[32]))^ = walk_ctx.Rbp
			(cast(^u32)(&frame[44]))^ = 3
			(cast(^u64)(&frame[48]))^ = walk_ctx.Rsp
			(cast(^u32)(&frame[60]))^ = 3
			n = crash_append(buf[:], 0, "[crash] walk:")
			for _ in 0 ..< 24 {
				ok := CRASH_STACKWALK(
					0x8664,
					windows.GetCurrentProcess(),
					windows.GetCurrentThread(),
					rawptr(&frame),
					rawptr(&walk_ctx),
					nil,
					cast(rawptr)CRASH_FTA,
					cast(rawptr)CRASH_GMB,
					nil,
				)
				if !ok do break
				pc := (cast(^u64)(&frame[0]))^
				if pc == 0 do break
				n = crash_append(buf[:], n, " ")
				n = crash_append_module(buf[:], n, pc)
				if n > len(buf) - 128 do break
			}
			n = crash_append(buf[:], n, "\n")
			crash_write(buf[:], n)
		}
	}
	return windows.EXCEPTION_CONTINUE_SEARCH
}

@(private = "file")
crash_write :: proc "contextless" (buf: []u8, n: int) {
	written: windows.DWORD
	_ = windows.WriteFile(
		windows.GetStdHandle(windows.STD_ERROR_HANDLE),
		rawptr(&buf[0]),
		windows.DWORD(n),
		&written,
		nil,
	)
}

@(private = "file")
crash_append_module :: proc "contextless" (buf: []u8, start: int, addr: u64) -> int {
	n := start
	if addr == 0 do return crash_append(buf[:], n, "null")
	mbi: windows.MEMORY_BASIC_INFORMATION
	if windows.VirtualQuery(cast(rawptr)uintptr(addr), &mbi, size_of(mbi)) == 0 {
		return crash_append(buf[:], n, "unmapped")
	}
	base := u64(uintptr(mbi.AllocationBase))
	wpath: [260]u16
	path_len := int(windows.GetModuleFileNameW(
		cast(windows.HMODULE)mbi.AllocationBase, &wpath[0], 260,
	))
	if path_len > 0 {
		file_start := 0
		for i in 0 ..< path_len {
			if wpath[i] == '\\' || wpath[i] == '/' do file_start = i + 1
		}
		for i in file_start ..< path_len {
			if n >= len(buf) do break
			buf[n] = u8(wpath[i] & 0x7F)
			n += 1
		}
	}
	if base != 0 {
		n = crash_append(buf[:], n, "+0x")
		n = crash_append_hexptr(buf[:], n, rawptr(uintptr(addr - base)))
	}
	return n
}

@(private = "file")
crash_append :: proc "contextless" (buf: []u8, start: int, s: string) -> int {
	n := start
	for i := 0; n < len(buf) && i < len(s); i += 1 {
		buf[n] = s[i]
		n += 1
	}
	return n
}

@(private = "file")
crash_append_dec32 :: proc "contextless" (buf: []u8, start: int, v: u32) -> int {
	n := start
	if v == 0 {
		buf[n] = '0'
		return n + 1
	}
	digits: [10]u8
	count := 0
	x := v
	for x > 0 && count < len(digits) {
		digits[count] = u8('0' + x % 10)
		x /= 10
		count += 1
	}
	for i := count - 1; i >= 0; i -= 1 {
		if n < len(buf) {
			buf[n] = digits[i]
			n += 1
		}
	}
	return n
}

@(private = "file")
crash_append_hex32 :: proc "contextless" (buf: []u8, start: int, v: u32) -> int {
	n := start
	for i := 7; i >= 0; i -= 1 {
		buf[n] = crash_hex_digit(u8((v >> u32(i * 4)) & 0xF))
		n += 1
	}
	return n
}

@(private = "file")
crash_append_hexptr :: proc "contextless" (buf: []u8, start: int, p: rawptr) -> int {
	v := u64(uintptr(p))
	n := start
	for i := 15; i >= 0; i -= 1 {
		buf[n] = crash_hex_digit(u8((v >> u32(i * 4)) & 0xF))
		n += 1
	}
	return n
}

@(private = "file")
crash_hex_digit :: proc "contextless" (v: u8) -> u8 {
	return v < 10 ? u8('0') + v : u8('a') + (v - 10)
}
