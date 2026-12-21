package rbs

import "base:runtime"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:time"
import win32 "core:sys/windows"

_read_dir_entries_windows :: proc(dir: string, allocator: runtime.Allocator) -> (entries: []os.File_Info, err: os.Error) {
	pattern, pattern_err := strings.concatenate({dir, "\\*"}, allocator)
	if pattern_err != nil do return nil, pattern_err
	defer delete(pattern, allocator)

	wpattern := win32.utf8_to_utf16(pattern, allocator)
	if wpattern == nil do return nil, .Invalid_Path
	defer delete(wpattern, allocator)

	data: win32.WIN32_FIND_DATAW
	handle := win32.FindFirstFileW(cstring16(raw_data(wpattern)), &data)
	if handle == win32.INVALID_HANDLE_VALUE {
		last := win32.GetLastError()
		if last == win32.ERROR_FILE_NOT_FOUND || last == win32.ERROR_PATH_NOT_FOUND {
			return nil, .Not_Exist
		}
		return nil, os.Platform_Error(last)
	}
	defer win32.FindClose(handle)

	list: [dynamic]os.File_Info
	defer if err != nil {
		for fi in list do os.file_info_delete(fi, allocator)
		delete(list)
	}

	for {
		name_len := 0
		for name_len < len(data.cFileName) && data.cFileName[name_len] != 0 {
			name_len += 1
		}
		if name_len > 0 &&
		   !(data.cFileName[0] == '.' && (name_len == 1 ||
		     (data.cFileName[1] == '.' && name_len == 2))) {
			name_buf: [1024]u8
			name := win32.wstring_to_utf8(name_buf[:], win32.wstring(raw_data(data.cFileName[:])), name_len)
			if len(name) > 0 {
				full, join_err := filepath.join({dir, name}, allocator)
				if join_err == nil {
					fi: os.File_Info
					fi.fullpath = full
					fi.name = filepath.base(full)
					fi.size = (i64(data.nFileSizeHigh) << 32) | i64(data.nFileSizeLow)
					fi.creation_time = time.unix(0, win32.FILETIME_as_unix_nanoseconds(data.ftCreationTime))
					fi.modification_time = time.unix(0, win32.FILETIME_as_unix_nanoseconds(data.ftLastWriteTime))
					fi.access_time = time.unix(0, win32.FILETIME_as_unix_nanoseconds(data.ftLastAccessTime))

					is_sym := data.dwFileAttributes & win32.FILE_ATTRIBUTE_REPARSE_POINT != 0 &&
					          (data.dwReserved0 == win32.IO_REPARSE_TAG_SYMLINK ||
					           data.dwReserved0 == win32.IO_REPARSE_TAG_MOUNT_POINT)
					if is_sym {
						fi.type = .Symlink
					} else if data.dwFileAttributes & win32.FILE_ATTRIBUTE_DIRECTORY != 0 {
						fi.type = .Directory
						fi.mode = os.Permissions_Default_Directory
					} else {
						fi.type = .Regular
						fi.mode = os.Permissions_Read_Write_All
					}
					append(&list, fi)
				}
			}
		}

		if !win32.FindNextFileW(handle, &data) do break
	}

	return list[:], nil
}
