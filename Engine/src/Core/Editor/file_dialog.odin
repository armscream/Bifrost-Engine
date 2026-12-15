package Editor

FILE_DIALOG_SERVICE_NAME    :: "BF_GPU.FileDialog"
FILE_DIALOG_SERVICE_VERSION :: u32(1)

FILE_DIALOG_PATH_CAP :: 1024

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
}

File_Dialog_Result :: struct {
	completion:  u64,
	has_path:    bool, // false for cancel or error
	path:        [FILE_DIALOG_PATH_CAP]u8,
	path_length: u32,
}

File_Dialog_Service_ABI :: struct {
	instance: rawptr,
	destroy:  proc(instance: rawptr),

	request: proc(instance: rawptr, request: ^File_Dialog_Request) -> bool,
	poll:    proc(instance: rawptr, out: ^File_Dialog_Result) -> bool,

	api_version: u32,
}
