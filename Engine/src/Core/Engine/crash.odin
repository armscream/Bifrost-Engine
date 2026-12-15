#+build windows

package Engine

import "core:sys/windows"

@(private)
engine_crash_install :: proc() {
	_ = windows.SetUnhandledExceptionFilter(engine_crash_filter)
}

@(private)
engine_crash_filter :: proc "system" (info: ^windows.EXCEPTION_POINTERS) -> windows.LONG {
	buf: [96]u8
	n := crash_append(buf[:], 0, "[crash] unhandled exception")

	if info != nil && info.ExceptionRecord != nil {
		n = crash_append(buf[:], n, " code=0x")
		n = crash_append_hex32(buf[:], n, info.ExceptionRecord.ExceptionCode)
		n = crash_append(buf[:], n, " address=0x")
		n = crash_append_hexptr(buf[:], n, info.ExceptionRecord.ExceptionAddress)
	}
	n = crash_append(buf[:], n, "\n")

	written: windows.DWORD
	_ = windows.WriteFile(
		windows.GetStdHandle(windows.STD_ERROR_HANDLE),
		rawptr(&buf[0]),
		windows.DWORD(n),
		&written,
		nil,
	)
	return windows.EXCEPTION_CONTINUE_SEARCH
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
