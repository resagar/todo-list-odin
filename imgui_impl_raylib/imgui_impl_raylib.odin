package imgui_impl_raylib

// Based on the raylib extras rlImGui: https://github.com/raylib-extras/rlImGui/blob/main/rlImGui.cpp
/* Usage:
import imgui_rl "imgui_impl_raylib"
import imgui "../../odin-imgui"
main :: proc() {
    rl.SetConfigFlags({ rl.ConfigFlag.WINDOW_RESIZABLE })
    rl.InitWindow(800, 600, "raylib basic window")
    defer rl.CloseWindow()
    imgui.CreateContext(nil)
	defer imgui.DestroyContext(nil)
    imgui_rl.init()
	defer imgui_rl.shutdown()
    imgui_rl.build_font_atlas()
    for !rl.WindowShouldClose() {
		imgui_rl.process_events()
		imgui_rl.new_frame()
		imgui.NewFrame()
        rl.BeginDrawing()
		rl.ClearBackground(rl.RAYWHITE)
        imgui.ShowDemoWindow(nil)
        imgui.Render()
		imgui_rl.render_draw_data(imgui.GetDrawData())
        rl.EndDrawing()
    }
}
*/

import "core:c"
import "core:math"
import "core:mem"

// Follow build instruction for imgui bindings in: https://gitlab.com/L-4/odin-imgui
import imgui "../deps/imgui"
import "vendor:raylib"
import rl "vendor:raylib/rlgl"

current_mouse_cursor: imgui.MouseCursor = imgui.MouseCursor.COUNT
mouse_cursor_map: [imgui.MouseCursor.COUNT]raylib.MouseCursor

last_frame_focused := false
last_control_pressed := false
last_shift_pressed := false
last_alt_pressed := false
last_super_pressed := false

raylib_key_map: map[raylib.KeyboardKey]imgui.Key = {}

init :: proc() -> bool {
	setup_globals()
	setup_keymap()
	setup_mouse_cursor()
	setup_backend()

	return true
}

build_font_atlas :: proc() -> mem.Allocator_Error {
	io: ^imgui.IO = imgui.GetIO()

	pixels: ^c.uchar
	width, height: c.int
	imgui.FontAtlas_GetTexDataAsRGBA32(io.Fonts, &pixels, &width, &height, nil)
	image: raylib.Image = raylib.GenImageColor(width, height, raylib.BLANK)
	mem.copy(image.data, pixels, int(width * height * 4))

	font_texture: ^raylib.Texture2D = transmute(^raylib.Texture)io.Fonts.TexID
	if font_texture != nil && font_texture.id != 0 {
		raylib.UnloadTexture(font_texture^)
		mem.free(font_texture)
	}

	font_texture =
	cast(^raylib.Texture2D)(mem.alloc(
			size_of(raylib.Texture2D),
			align_of(raylib.Texture2D),
		) or_return)
	font_texture^ = raylib.LoadTextureFromImage(image)
	raylib.UnloadImage(image)
	io.Fonts.TexID = font_texture

	return nil
}

shutdown :: proc() {
	io: ^imgui.IO = imgui.GetIO()
	font_texture: ^raylib.Texture2D = transmute(^raylib.Texture)io.Fonts.TexID

	if font_texture != nil && font_texture.id != 0 {
		raylib.UnloadTexture(font_texture^)
		mem.free(font_texture)
	}

	io.Fonts.TexID = nil
}

new_frame :: proc() {
	io: ^imgui.IO = imgui.GetIO()

	if raylib.IsWindowFullscreen() {
		monitor := raylib.GetCurrentMonitor()
		io.DisplaySize.x = f32(raylib.GetMonitorWidth(monitor))
		io.DisplaySize.y = f32(raylib.GetMonitorHeight(monitor))
	} else {
		io.DisplaySize.x = f32(raylib.GetScreenWidth())
		io.DisplaySize.y = f32(raylib.GetScreenHeight())
	}

	io.DisplayFramebufferScale = raylib.GetWindowScaleDPI()
	io.DeltaTime = raylib.GetFrameTime()

	if io.WantSetMousePos {
		raylib.SetMousePosition(c.int(io.MousePos.x), c.int(io.MousePos.y))
	} else {
		mouse_pos := raylib.GetMousePosition()
		imgui.IO_AddMousePosEvent(io, mouse_pos.x, mouse_pos.y)
	}

	set_mouse_event :: proc(io: ^imgui.IO, rl_mouse: raylib.MouseButton, imgui_mouse: c.int) {
		if raylib.IsMouseButtonPressed(rl_mouse) {
			imgui.IO_AddMouseButtonEvent(io, imgui_mouse, true)
		} else if raylib.IsMouseButtonReleased(rl_mouse) {
			imgui.IO_AddMouseButtonEvent(io, imgui_mouse, false)
		}
	}

	set_mouse_event(io, raylib.MouseButton.LEFT, c.int(imgui.MouseButton.Left))
	set_mouse_event(io, raylib.MouseButton.RIGHT, c.int(imgui.MouseButton.Right))
	set_mouse_event(io, raylib.MouseButton.MIDDLE, c.int(imgui.MouseButton.Middle))
	set_mouse_event(io, raylib.MouseButton.FORWARD, c.int(imgui.MouseButton.Middle) + 1)
	set_mouse_event(io, raylib.MouseButton.BACK, c.int(imgui.MouseButton.Middle) + 2)

	mouse_wheel := raylib.GetMouseWheelMoveV()
	imgui.IO_AddMouseWheelEvent(io, mouse_wheel.x, mouse_wheel.y)

	if imgui.ConfigFlag.NoMouseCursorChange not_in io.ConfigFlags {
		imgui_cursor: imgui.MouseCursor = imgui.GetMouseCursor()
		if imgui_cursor != current_mouse_cursor || io.MouseDrawCursor {
			current_mouse_cursor = imgui_cursor
			if io.MouseDrawCursor || imgui_cursor == imgui.MouseCursor.None {
				raylib.HideCursor()
			} else {
				raylib.ShowCursor()
				if c.int(imgui_cursor) > -1 && imgui_cursor < imgui.MouseCursor.COUNT {
					raylib.SetMouseCursor(mouse_cursor_map[imgui_cursor])
				} else {
					raylib.SetMouseCursor(raylib.MouseCursor.DEFAULT)
				}
			}
		}
	}
}

render_draw_data :: proc(draw_data: ^imgui.DrawData) {
	rl.DrawRenderBatchActive()
	rl.DisableBackfaceCulling()

	command_lists: []^imgui.DrawList = mem.slice_ptr(
		draw_data.CmdLists.Data,
		int(draw_data.CmdLists.Size),
	)
	for command_list in command_lists {
		cmd_slice: []imgui.DrawCmd = mem.slice_ptr(
			command_list.CmdBuffer.Data,
			int(command_list.CmdBuffer.Size),
		)
		for i in 0 ..< command_list.CmdBuffer.Size {
			cmd := cmd_slice[i]
			enable_scissor(
				cmd.ClipRect.x - draw_data.DisplayPos.x,
				cmd.ClipRect.y,
				cmd.ClipRect.z - (cmd.ClipRect.x - draw_data.DisplayPos.x),
				cmd.ClipRect.w - (cmd.ClipRect.y - draw_data.DisplayPos.y),
			)

			if cmd.UserCallback != nil {
				cmd.UserCallback(command_list, &cmd)
				continue
			}

			render_triangles(
				cmd.ElemCount,
				cmd.IdxOffset,
				command_list.IdxBuffer,
				command_list.VtxBuffer,
				cmd.TextureId,
			)
			rl.DrawRenderBatchActive()
		}
	}

	rl.SetTexture(0)
	rl.DisableScissorTest()
	rl.EnableBackfaceCulling()
}

@(private)
enable_scissor :: proc(x: f32, y: f32, width: f32, height: f32) {
	rl.EnableScissorTest()
	io: ^imgui.IO = imgui.GetIO()

	rl.Scissor(
		i32(x * io.DisplayFramebufferScale.x),
		i32((io.DisplaySize.y - math.floor(y + height)) * io.DisplayFramebufferScale.y),
		i32(width * io.DisplayFramebufferScale.x),
		i32(height * io.DisplayFramebufferScale.y),
	)
}

@(private)
render_triangles :: proc(
	count: u32,
	index_start: u32,
	index_buffer: imgui.Vector_DrawIdx,
	vert_buffer: imgui.Vector_DrawVert,
	texture_ptr: imgui.TextureID,
) {
	if count < 3 {
		return
	}

	texture: ^raylib.Texture = transmute(^raylib.Texture)texture_ptr

	texture_id: u32 = (texture == nil) ? 0 : texture.id

	rl.Begin(rl.TRIANGLES)
	rl.SetTexture(texture_id)

	index_slice: []imgui.DrawIdx = mem.slice_ptr(index_buffer.Data, int(index_buffer.Size))
	vert_slice: []imgui.DrawVert = mem.slice_ptr(vert_buffer.Data, int(vert_buffer.Size))

	for i: u32 = 0; i <= (count - 3); i += 3 {
		if rl.CheckRenderBatchLimit(3) != 0 {
			rl.Begin(rl.TRIANGLES)
			rl.SetTexture(texture_id)
		}

		index_a := index_slice[index_start + i]
		index_b := index_slice[index_start + i + 1]
		index_c := index_slice[index_start + i + 2]

		vertex_a := vert_slice[index_a]
		vertex_b := vert_slice[index_b]
		vertex_c := vert_slice[index_c]

		draw_triangle_vert :: proc(vert: imgui.DrawVert) {
			c: raylib.Color = transmute(raylib.Color)vert.col
			rl.Color4ub(c.r, c.g, c.b, c.a)
			rl.TexCoord2f(vert.uv.x, vert.uv.y)
			rl.Vertex2f(vert.pos.x, vert.pos.y)
		}

		draw_triangle_vert(vertex_a)
		draw_triangle_vert(vertex_b)
		draw_triangle_vert(vertex_c)
	}

	rl.End()
}

is_control_down :: proc() -> bool {return(
		raylib.IsKeyDown(raylib.KeyboardKey.RIGHT_CONTROL) ||
		raylib.IsKeyDown(raylib.KeyboardKey.LEFT_CONTROL) \
	)}
is_shift_down :: proc() -> bool {return(
		raylib.IsKeyDown(raylib.KeyboardKey.RIGHT_SHIFT) ||
		raylib.IsKeyDown(raylib.KeyboardKey.LEFT_SHIFT) \
	)}
is_alt_down :: proc() -> bool {return(
		raylib.IsKeyDown(raylib.KeyboardKey.RIGHT_ALT) ||
		raylib.IsKeyDown(raylib.KeyboardKey.LEFT_ALT) \
	)}
is_super_down :: proc() -> bool {return(
		raylib.IsKeyDown(raylib.KeyboardKey.RIGHT_SUPER) ||
		raylib.IsKeyDown(raylib.KeyboardKey.LEFT_SUPER) \
	)}

process_events :: proc() -> bool {
	io: ^imgui.IO = imgui.GetIO()

	focused := raylib.IsWindowFocused()
	if (focused != last_frame_focused) {
		imgui.IO_AddFocusEvent(io, focused)
	}
	last_frame_focused = focused

	// Handle modifers for key evets so that shortcuts work
	ctrl_down := is_control_down()
	if ctrl_down != last_control_pressed {
		imgui.IO_AddKeyEvent(io, imgui.Key.ImGuiMod_Ctrl, ctrl_down)
	}
	last_control_pressed = ctrl_down

	shift_down := is_shift_down()
	if shift_down != last_shift_pressed {
		imgui.IO_AddKeyEvent(io, imgui.Key.ImGuiMod_Shift, shift_down)
	}
	last_shift_pressed = shift_down

	alt_down := is_alt_down()
	if alt_down != last_alt_pressed {
		imgui.IO_AddKeyEvent(io, imgui.Key.ImGuiMod_Alt, alt_down)
	}
	last_alt_pressed = alt_down

	super_down := is_super_down()
	if super_down != last_super_pressed {
		imgui.IO_AddKeyEvent(io, imgui.Key.ImGuiMod_Super, super_down)
	}
	last_super_pressed = super_down

	// Get pressed keys, they are in event order
	key_id: raylib.KeyboardKey = raylib.GetKeyPressed()
	for key_id != raylib.KeyboardKey.KEY_NULL {
		key, ok := raylib_key_map[key_id]
		if ok {
			imgui.IO_AddKeyEvent(io, key, true)
		}

		key_id = raylib.GetKeyPressed()
	}

	// Check for released keys
	for key in raylib_key_map {
		if raylib.IsKeyReleased(key) {
			imgui.IO_AddKeyEvent(io, raylib_key_map[key], false)
		}
	}

	// Add text input in order
	pressed: rune = raylib.GetCharPressed()
	for pressed != 0 {
		imgui.IO_AddInputCharacter(io, u32(pressed))
		pressed = raylib.GetCharPressed()
	}

	return true
}

@(private)
setup_globals :: proc() {
	last_frame_focused = raylib.IsWindowFocused()
	last_control_pressed = false
	last_shift_pressed = false
	last_alt_pressed = false
	last_super_pressed = false
}

@(private)
setup_keymap :: proc() {
	raylib_key_map[raylib.KeyboardKey.APOSTROPHE] = imgui.Key.Apostrophe
	raylib_key_map[raylib.KeyboardKey.COMMA] = imgui.Key.Comma
	raylib_key_map[raylib.KeyboardKey.MINUS] = imgui.Key.Minus
	raylib_key_map[raylib.KeyboardKey.PERIOD] = imgui.Key.Period
	raylib_key_map[raylib.KeyboardKey.SLASH] = imgui.Key.Slash
	raylib_key_map[raylib.KeyboardKey.ZERO] = imgui.Key._0
	raylib_key_map[raylib.KeyboardKey.ONE] = imgui.Key._1
	raylib_key_map[raylib.KeyboardKey.TWO] = imgui.Key._2
	raylib_key_map[raylib.KeyboardKey.THREE] = imgui.Key._3
	raylib_key_map[raylib.KeyboardKey.FOUR] = imgui.Key._4
	raylib_key_map[raylib.KeyboardKey.FIVE] = imgui.Key._5
	raylib_key_map[raylib.KeyboardKey.SIX] = imgui.Key._6
	raylib_key_map[raylib.KeyboardKey.SEVEN] = imgui.Key._7
	raylib_key_map[raylib.KeyboardKey.EIGHT] = imgui.Key._8
	raylib_key_map[raylib.KeyboardKey.NINE] = imgui.Key._9
	raylib_key_map[raylib.KeyboardKey.SEMICOLON] = imgui.Key.Semicolon
	raylib_key_map[raylib.KeyboardKey.EQUAL] = imgui.Key.Equal
	raylib_key_map[raylib.KeyboardKey.A] = imgui.Key.A
	raylib_key_map[raylib.KeyboardKey.B] = imgui.Key.B
	raylib_key_map[raylib.KeyboardKey.C] = imgui.Key.C
	raylib_key_map[raylib.KeyboardKey.D] = imgui.Key.D
	raylib_key_map[raylib.KeyboardKey.E] = imgui.Key.E
	raylib_key_map[raylib.KeyboardKey.F] = imgui.Key.F
	raylib_key_map[raylib.KeyboardKey.G] = imgui.Key.G
	raylib_key_map[raylib.KeyboardKey.H] = imgui.Key.H
	raylib_key_map[raylib.KeyboardKey.I] = imgui.Key.I
	raylib_key_map[raylib.KeyboardKey.J] = imgui.Key.J
	raylib_key_map[raylib.KeyboardKey.K] = imgui.Key.K
	raylib_key_map[raylib.KeyboardKey.L] = imgui.Key.L
	raylib_key_map[raylib.KeyboardKey.M] = imgui.Key.M
	raylib_key_map[raylib.KeyboardKey.N] = imgui.Key.N
	raylib_key_map[raylib.KeyboardKey.O] = imgui.Key.O
	raylib_key_map[raylib.KeyboardKey.P] = imgui.Key.P
	raylib_key_map[raylib.KeyboardKey.Q] = imgui.Key.Q
	raylib_key_map[raylib.KeyboardKey.R] = imgui.Key.R
	raylib_key_map[raylib.KeyboardKey.S] = imgui.Key.S
	raylib_key_map[raylib.KeyboardKey.T] = imgui.Key.T
	raylib_key_map[raylib.KeyboardKey.U] = imgui.Key.U
	raylib_key_map[raylib.KeyboardKey.V] = imgui.Key.V
	raylib_key_map[raylib.KeyboardKey.W] = imgui.Key.W
	raylib_key_map[raylib.KeyboardKey.X] = imgui.Key.X
	raylib_key_map[raylib.KeyboardKey.Y] = imgui.Key.Y
	raylib_key_map[raylib.KeyboardKey.Z] = imgui.Key.Z
	raylib_key_map[raylib.KeyboardKey.SPACE] = imgui.Key.Space
	raylib_key_map[raylib.KeyboardKey.ESCAPE] = imgui.Key.Escape
	raylib_key_map[raylib.KeyboardKey.ENTER] = imgui.Key.Enter
	raylib_key_map[raylib.KeyboardKey.TAB] = imgui.Key.Tab
	raylib_key_map[raylib.KeyboardKey.BACKSPACE] = imgui.Key.Backspace
	raylib_key_map[raylib.KeyboardKey.INSERT] = imgui.Key.Insert
	raylib_key_map[raylib.KeyboardKey.DELETE] = imgui.Key.Delete
	raylib_key_map[raylib.KeyboardKey.RIGHT] = imgui.Key.RightArrow
	raylib_key_map[raylib.KeyboardKey.LEFT] = imgui.Key.LeftArrow
	raylib_key_map[raylib.KeyboardKey.DOWN] = imgui.Key.DownArrow
	raylib_key_map[raylib.KeyboardKey.UP] = imgui.Key.UpArrow
	raylib_key_map[raylib.KeyboardKey.PAGE_UP] = imgui.Key.PageUp
	raylib_key_map[raylib.KeyboardKey.PAGE_DOWN] = imgui.Key.PageDown
	raylib_key_map[raylib.KeyboardKey.HOME] = imgui.Key.Home
	raylib_key_map[raylib.KeyboardKey.END] = imgui.Key.End
	raylib_key_map[raylib.KeyboardKey.CAPS_LOCK] = imgui.Key.CapsLock
	raylib_key_map[raylib.KeyboardKey.SCROLL_LOCK] = imgui.Key.ScrollLock
	raylib_key_map[raylib.KeyboardKey.NUM_LOCK] = imgui.Key.NumLock
	raylib_key_map[raylib.KeyboardKey.PRINT_SCREEN] = imgui.Key.PrintScreen
	raylib_key_map[raylib.KeyboardKey.PAUSE] = imgui.Key.Pause
	raylib_key_map[raylib.KeyboardKey.F1] = imgui.Key.F1
	raylib_key_map[raylib.KeyboardKey.F2] = imgui.Key.F2
	raylib_key_map[raylib.KeyboardKey.F3] = imgui.Key.F3
	raylib_key_map[raylib.KeyboardKey.F4] = imgui.Key.F4
	raylib_key_map[raylib.KeyboardKey.F5] = imgui.Key.F5
	raylib_key_map[raylib.KeyboardKey.F6] = imgui.Key.F6
	raylib_key_map[raylib.KeyboardKey.F7] = imgui.Key.F7
	raylib_key_map[raylib.KeyboardKey.F8] = imgui.Key.F8
	raylib_key_map[raylib.KeyboardKey.F9] = imgui.Key.F9
	raylib_key_map[raylib.KeyboardKey.F10] = imgui.Key.F10
	raylib_key_map[raylib.KeyboardKey.F11] = imgui.Key.F11
	raylib_key_map[raylib.KeyboardKey.F12] = imgui.Key.F12
	raylib_key_map[raylib.KeyboardKey.LEFT_SHIFT] = imgui.Key.LeftShift
	raylib_key_map[raylib.KeyboardKey.LEFT_CONTROL] = imgui.Key.LeftCtrl
	raylib_key_map[raylib.KeyboardKey.LEFT_ALT] = imgui.Key.LeftAlt
	raylib_key_map[raylib.KeyboardKey.LEFT_SUPER] = imgui.Key.LeftSuper
	raylib_key_map[raylib.KeyboardKey.RIGHT_SHIFT] = imgui.Key.RightShift
	raylib_key_map[raylib.KeyboardKey.RIGHT_CONTROL] = imgui.Key.RightCtrl
	raylib_key_map[raylib.KeyboardKey.RIGHT_ALT] = imgui.Key.RightAlt
	raylib_key_map[raylib.KeyboardKey.RIGHT_SUPER] = imgui.Key.RightSuper
	raylib_key_map[raylib.KeyboardKey.KB_MENU] = imgui.Key.Menu
	raylib_key_map[raylib.KeyboardKey.LEFT_BRACKET] = imgui.Key.LeftBracket
	raylib_key_map[raylib.KeyboardKey.BACKSLASH] = imgui.Key.Backslash
	raylib_key_map[raylib.KeyboardKey.RIGHT_BRACKET] = imgui.Key.RightBracket
	raylib_key_map[raylib.KeyboardKey.GRAVE] = imgui.Key.GraveAccent
	raylib_key_map[raylib.KeyboardKey.KP_0] = imgui.Key.Keypad0
	raylib_key_map[raylib.KeyboardKey.KP_1] = imgui.Key.Keypad1
	raylib_key_map[raylib.KeyboardKey.KP_2] = imgui.Key.Keypad2
	raylib_key_map[raylib.KeyboardKey.KP_3] = imgui.Key.Keypad3
	raylib_key_map[raylib.KeyboardKey.KP_4] = imgui.Key.Keypad4
	raylib_key_map[raylib.KeyboardKey.KP_5] = imgui.Key.Keypad5
	raylib_key_map[raylib.KeyboardKey.KP_6] = imgui.Key.Keypad6
	raylib_key_map[raylib.KeyboardKey.KP_7] = imgui.Key.Keypad7
	raylib_key_map[raylib.KeyboardKey.KP_8] = imgui.Key.Keypad8
	raylib_key_map[raylib.KeyboardKey.KP_9] = imgui.Key.Keypad9
	raylib_key_map[raylib.KeyboardKey.KP_DECIMAL] = imgui.Key.KeypadDecimal
	raylib_key_map[raylib.KeyboardKey.KP_DIVIDE] = imgui.Key.KeypadDivide
	raylib_key_map[raylib.KeyboardKey.KP_MULTIPLY] = imgui.Key.KeypadMultiply
	raylib_key_map[raylib.KeyboardKey.KP_SUBTRACT] = imgui.Key.KeypadSubtract
	raylib_key_map[raylib.KeyboardKey.KP_ADD] = imgui.Key.KeypadAdd
	raylib_key_map[raylib.KeyboardKey.KP_ENTER] = imgui.Key.KeypadEnter
	raylib_key_map[raylib.KeyboardKey.KP_EQUAL] = imgui.Key.KeypadEqual
}

@(private)
setup_mouse_cursor :: proc() {
	mouse_cursor_map[imgui.MouseCursor.Arrow] = raylib.MouseCursor.ARROW
	mouse_cursor_map[imgui.MouseCursor.TextInput] = raylib.MouseCursor.IBEAM
	mouse_cursor_map[imgui.MouseCursor.Hand] = raylib.MouseCursor.POINTING_HAND
	mouse_cursor_map[imgui.MouseCursor.ResizeAll] = raylib.MouseCursor.RESIZE_ALL
	mouse_cursor_map[imgui.MouseCursor.ResizeEW] = raylib.MouseCursor.RESIZE_EW
	mouse_cursor_map[imgui.MouseCursor.ResizeNESW] = raylib.MouseCursor.RESIZE_NESW
	mouse_cursor_map[imgui.MouseCursor.ResizeNS] = raylib.MouseCursor.RESIZE_NS
	mouse_cursor_map[imgui.MouseCursor.ResizeNWSE] = raylib.MouseCursor.RESIZE_NWSE
	mouse_cursor_map[imgui.MouseCursor.NotAllowed] = raylib.MouseCursor.NOT_ALLOWED
}

@(private)
setup_backend :: proc() {
	io: ^imgui.IO = imgui.GetIO()
	io.BackendPlatformName = "imgui_impl_raylib"

	io.BackendFlags |= {imgui.BackendFlag.HasMouseCursors}

	io.MousePos = {0, 0}

	io.SetClipboardTextFn = set_clip_text_callback
	io.GetClipboardTextFn = get_clip_text_callback

	io.ClipboardUserData = nil
}

@(private)
set_clip_text_callback :: proc "c" (user_data: rawptr, text: cstring) {
	raylib.SetClipboardText(text)
}

@(private)
get_clip_text_callback :: proc "c" (user_data: rawptr) -> cstring {
	return raylib.GetClipboardText()
}
