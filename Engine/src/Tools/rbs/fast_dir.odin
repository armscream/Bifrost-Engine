package rbs

import "core:os"

// read_dir_entries_fast behaves like os.read_all_directory_by_path, but on
// Windows reads WIN32_FIND_DATAW directly instead of opening every entry to
// fill in its inode/device. Build walks inspect thousands of files per run;
// core:os's per-entry CreateFileW made them 10x slower on this machine.
// Callers own the result exactly like os.read_all_directory_by_path:
// os.file_info_delete each entry then delete the slice.
read_dir_entries_fast :: proc(dir: string, allocator := context.allocator) -> (entries: []os.File_Info, err: os.Error) {
	when ODIN_OS == .Windows {
		return _read_dir_entries_windows(dir, allocator)
	} else {
		return os.read_all_directory_by_path(dir, allocator)
	}
}
