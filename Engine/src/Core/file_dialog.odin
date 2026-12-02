// Engine/src/Core/file_dialog.odin
//
// Native file-dialog request surface. BF_GPU owns SDL and the main-thread
// pump, so it registers this service. Workers (the editor's DAG systems and
// widget callbacks) only queue a request and poll completions; no SDL call
// happens on their thread.
//
// Strings passed to `request` are borrowed for the call; the service copies
// them into fixed storage. Results carry a fixed path buffer, so nothing
// allocated crosses the DLL boundary and a cancelled dialog allocates nothing.
package Core

FILE_DIALOG_SERVICE_NAME    :: "BF_GPU.FileDialog"
FILE_DIALOG_SERVICE_VERSION :: u32(1)

FILE_DIALOG_PATH_CAP :: 1024

File_Dialog_Kind :: enum u32 {
	Open,
	Save,
}

// File_Dialog_Filter mirrors SDL_DialogFileFilter. The service copies both
// strings before `request` returns.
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

// File_Dialog_Service_ABI is implemented by the windowing module behind
// FILE_DIALOG_SERVICE_NAME.
File_Dialog_Service_ABI :: struct {
	instance: rawptr,
	destroy:  proc(instance: rawptr),

	// request queues a dialog. Safe from any thread; returns false when the
	// queue is full or the request is malformed.
	request: proc(instance: rawptr, request: ^File_Dialog_Request) -> bool,
	// poll pops one completion. Call from the owning DAG system; an empty
	// queue returns false and leaves `out` untouched.
	poll:    proc(instance: rawptr, out: ^File_Dialog_Result) -> bool,

	api_version: u32,
}
