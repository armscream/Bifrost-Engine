package Core


Version :: struct {
	major: u32,
	minor: u32,
	patch: u32,
}

BASEVERSION :: Version{0, 0, 1}


ServiceHandle :: struct {
	idx: u32,
	gen: u32,
}

INVALID_SERVICE_HANDLE :: ServiceHandle {
	idx = 0,
	gen = 0,
}

ResourceHandle :: struct {
	idx: u32,
	gen: u32,
}

INVALID_RESOURCE_HANDLE :: ResourceHandle {
	idx = 0,
	gen = 0,
}

EventHandle :: struct {
	idx: u32,
	gen: u32,
}

INVALID_EVENT_HANDLE :: EventHandle {
	idx = 0,
	gen = 0,
}