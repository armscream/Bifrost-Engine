package Editor

FILE_DIALOG_SERVICE_NAME    :: "BF_GPU.FileDialog"
FILE_DIALOG_SERVICE_VERSION :: u32(1)

FILE_DIALOG_PATH_CAP :: 1024
FILE_DIALOG_MAX_PATHS :: 16

File_Dialog_Kind :: enum u32 {
	Open,
	Save,
}

File_Dialog_Filter :: struct {
	name:    cstring,
	pattern: cstring,
}

File_Dialog_Request :: struct {
	kind:             File_Dialog_Kind,
	completion:       u64, // opaque id echoed in the result
	filters:          [^]File_Dialog_Filter,
	filter_count:     u32,
	default_location: cstring, // optional
	allow_multiple:   bool,    // Open dialogs may pick several files
}

File_Dialog_Result :: struct {
	completion:   u64,
	path_count:   u32, // 0 for cancel or error
	path_lengths: [FILE_DIALOG_MAX_PATHS]u32,
	paths:        [FILE_DIALOG_MAX_PATHS][FILE_DIALOG_PATH_CAP]u8,
}

// file_dialog_result_path returns the view of path `index`. The bytes live in
// the result, so the caller must copy them before the next poll overwrites it.
file_dialog_result_path :: proc(res: ^File_Dialog_Result, index := 0) -> string {
	if res == nil || index < 0 || index >= int(res.path_count) || index >= FILE_DIALOG_MAX_PATHS {
		return ""
	}
	n := min(int(res.path_lengths[index]), FILE_DIALOG_PATH_CAP)
	return string(res.paths[index][:n])
}

File_Dialog_Service_ABI :: struct {
	instance: rawptr,
	destroy:  proc(instance: rawptr),

	request: proc(instance: rawptr, request: ^File_Dialog_Request) -> bool,
	poll:    proc(instance: rawptr, out: ^File_Dialog_Result) -> bool,

	api_version: u32,
}
