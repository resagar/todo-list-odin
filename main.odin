package main


import imgui_rl "./imgui_impl_raylib"
import "core:c"
import "core:mem"
import "core:strings"
import imgui "deps/imgui"
import rl "vendor:raylib"


main :: proc() {
	rl.SetConfigFlags({rl.ConfigFlag.WINDOW_RESIZABLE})
	rl.InitWindow(800, 600, "raylib basic window")

	defer rl.CloseWindow()

	imgui.CreateContext()

	defer imgui.DestroyContext(nil)

	imgui_rl.init()

	defer imgui_rl.shutdown()

	imgui_rl.build_font_atlas()

	input_text := [256]u8{}
	tasks := [dynamic]string{}

	for !rl.WindowShouldClose() {
		imgui_rl.process_events()
		imgui_rl.new_frame()
		imgui.NewFrame()
		rl.BeginDrawing()
		rl.ClearBackground(rl.RAYWHITE)
		// imgui.ShowDemoWindow(nil)
		p_open := true
		imgui.Begin("first window", &p_open, {.NoCollapse, .MenuBar})
		// if imgui.BeginMenuBar() {
		//
		// 	if imgui.BeginMenu("file") {
		//
		// 		imgui.EndMenu()
		// 	}
		// 	imgui.EndMenuBar()
		// }

		imgui.Text("hello world")

		if imgui.InputText(
			"##NewTask",
			cstring(raw_data(input_text[:])),
			len(input_text),
			{.AutoSelectAll, .EnterReturnsTrue},
		) {

			if input_text[0] != 0 {
				append(&tasks, strings.clone_from_bytes(input_text[:]))

				input_text = [256]u8{}
			}
		}

		imgui.SameLine()
		if imgui.Button("Agregar") && input_text[0] != 0 {
			append(&tasks, strings.clone_from_bytes(input_text[:]))
			input_text = [256]u8{}
		}

		imgui.Separator()
		for task, i in tasks {
			imgui.PushIDInt(c.int(i))
			imgui.Text(strings.clone_to_cstring(task))
			imgui.PopID()
		}
		imgui.End()
		imgui.Render()
		imgui_rl.render_draw_data(imgui.GetDrawData())
		rl.EndDrawing()
	}
	for task in tasks do delete(task)
	delete(tasks)
}
