package rcp

import "core:fmt"
import "core:sync"

Processor_Type :: enum {
    Shader
}

// Compiles run on several worker threads; serialize the log line so concurrent
// `[Shader] Processing ...` writes cannot interleave mid-line.
@(private="file")
LOG_MUTEX: sync.Mutex

log_processor :: proc(type: Processor_Type, path: string, out: string) {
    sync.mutex_lock(&LOG_MUTEX)
    defer sync.mutex_unlock(&LOG_MUTEX)

    type_str := get_processor_type_str(type)
    fmt.printfln("[%s] Processing %s -> %s", type_str, path, out)
}

@(private="file")
get_processor_type_str :: proc(type: Processor_Type) -> string {
    switch type {
        case .Shader:
            return "Shader"
    }

    return ""
}
