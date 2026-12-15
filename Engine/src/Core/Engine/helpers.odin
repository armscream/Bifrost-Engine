package Engine

import Core ".."


@(private)
version_is_zero :: proc(version: Core.Version) -> bool {
	return version.major == 0 && version.minor == 0 && version.patch == 0
}

@(private)
version_compare :: proc(a: Core.Version, b: Core.Version) -> int {
	if a.major != b.major do return a.major < b.major ? -1 : 1
	if a.minor != b.minor do return a.minor < b.minor ? -1 : 1
	if a.patch != b.patch do return a.patch < b.patch ? -1 : 1
	return 0
}

@(private)
version_in_range :: proc(version: Core.Version, min_version: Core.Version, max_version: Core.Version) -> bool {
	if version_compare(version, min_version) < 0 do return false
	if !version_is_zero(max_version) {
		if version_compare(version, max_version) > 0 do return false
	}
	return true
}

@(private)
version_satisfies :: proc(version: Core.Version, dependency: Core.Lib_Dependency) -> bool {
	if dependency.has_min_version {
		if version_compare(version, dependency.min_version) < 0 do return false
	}
	if dependency.has_max_version {
		if version_compare(version, dependency.max_version) > 0 do return false
	}
	return true
}