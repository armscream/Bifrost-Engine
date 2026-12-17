// Engine/src/Tools/physics_samples/main.odin
//
// Headless generator for the shipped sample physics assets.
//
// Usage:
//
//     odin run Engine/src/Tools/physics_samples -- [output_dir]
//
// `output_dir` defaults to Project/import/physics relative to the repository
// root. The output is deterministic so regenerating produces the same bytes.

package physics_samples

import "core:fmt"
import "core:os"

import cook "../asset_cook"

DEFAULT_OUTPUT_DIR :: "Project/import/physics"

main :: proc() {
	output_dir := DEFAULT_OUTPUT_DIR
	if len(os.args) > 1 do output_dir = os.args[1]
	write := cook.cook_write_physics_sample_assets(output_dir)
	if !write.ok {
		fmt.eprintfln("physics_samples: %s", write.message)
		os.exit(1)
	}
	fmt.printfln("physics_samples: wrote sample assets to %s", output_dir)
}
