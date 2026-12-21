#pragma once
// GameMenu (game/draw/menu.gd) in C++ for the Visualizer's own menus (the toolbar, the tutorial pop-up, the two
// banners): imf::AbstractMenu with its SwitchMenuItem, the menu's clocks, the items the code drives by instance name,
// its quads as SpriteDraw.flatten_live walks the live tree (kept while what the walk reads stays), item_state /
// item_box / item_color, and LabelMenuItem::Draw's glyph quads (the layout from BmFont, kept). The other screens
// (won, pause, extra screens) keep the GDScript GameMenu.
#include "draw_core.h"

class DrawMenu : public godot::RefCounted {
	GDCLASS(DrawMenu, godot::RefCounted)

protected:
	static void _bind_methods();

public:
	enum { IDLE = 0, INTRO = 1, OUTRO = 2, NONE = 3 };

	void init(DrawCore *core, const godot::String &def, const godot::String &format);

	int64_t get_anim() const { return anim; }
	bool get_outro_done() const { return outro_done; }
	godot::Vector2 get_origin() const { return origin; }
	void set_origin(const godot::Vector2 &p) { origin = p; }
	godot::Callable get_on_update() const { return on_update; }
	void set_on_update(const godot::Callable &c) { on_update = c; }
	bool switch_visible() const { return sw && sw->visible; }

	void start_animation(int64_t n);
	void exit();
	void update(double dt);
	void set_visible(const godot::String &item, bool v);
	void set_pos(const godot::String &item, const godot::Vector2 &p);
	void goto_and_stop(const godot::String &item, const godot::String &label);
	void goto_and_play(const godot::String &item, int64_t f);
	void items_do_play(const godot::String &item);
	// the toolbar's arrows: shown -> every node named so visible (its clip from frame 0 when it turns visible), else hidden
	void arrow_show(const godot::String &item, bool show);
	godot::Color item_color(const godot::String &item);
	godot::Rect2 item_box(const godot::String &item);
	// AbstractMenu::Draw as ops ("quad", batch, ..., view2) into ops: ctl {"@depth"} with "@items" (items) and
	// {skip: false}; bar: the quads with source rect bar_rect cut to share of their width, coloured bar_col
	void draw_ops(godot::Array ops, int64_t batch, godot::Array view2, bool items, const godot::String &skip,
			bool has_bar, const godot::Rect2 &bar_rect, double share, const godot::Color &bar_col);
	// LabelMenuItem::Draw's glyph quads for item (its box and colour), text in font, as _label_at makes them
	void label_ops(godot::Array ops, int64_t batch, godot::Array view2, const godot::String &item, const godot::String &font,
			const godot::String &text, int64_t align, int64_t count, double s);

private:
	struct Link {
		draw::Clock *node;
		draw::Clock *kid;
		int idx;
	};
	struct State {
		bool ok = false;
		godot::Transform2D xf;
		godot::Color col;
		draw::Clock *node = nullptr;
	};
	struct KidSnap {
		draw::Clock *k;
		bool visible;
		uint8_t ov;
		godot::Vector2 opos;
		double orot;
		godot::Vector2 oscale;
		godot::Color otint;
	};
	struct Layout {
		godot::PackedFloat64Array ents;  // per entry: glyph x, y, w, h, pen x + offset x, pen y + offset y
		godot::Rect2 bounds;
		godot::Variant page;
	};
	struct LabelCache {
		godot::String font, text;
		godot::Rect2 box;
		int64_t align = -1;
		std::shared_ptr<Layout> lay;
		// the parts made last, and what they were made of
		std::shared_ptr<Layout> p_lay;
		int64_t p_count = 0;
		int64_t p_c32 = 0;
		double p_tx = 0, p_ty = 0, p_s = 0;
		std::vector<draw::Part> parts;
	};

	godot::Ref<DrawCore> core;
	draw::Clock root;
	draw::Clock *sw = nullptr;
	int anim = NONE;
	bool outro_done = false;
	godot::Vector2 origin = godot::Vector2(240.0, 160.0);
	godot::Callable on_update;
	godot::HashMap<godot::String, std::vector<draw::Clock *>> items_c;
	godot::HashMap<godot::String, std::vector<std::vector<Link>>> chains_c;
	// draw_ops' kept walk
	bool dc_valid = false;
	bool dc_items = false;
	godot::String dc_skip;
	godot::Transform2D dc_base;
	std::vector<std::pair<draw::Clock *, int>> dc_nodes;
	std::vector<KidSnap> dc_kids;
	std::vector<draw::Quad> dc_quads;
	std::vector<draw::Part> dc_parts;
	godot::HashMap<godot::String, LabelCache> labels_c;
	godot::Variant s_quad;

	void switch_start(int n);
	const std::vector<draw::Clock *> &items(const godot::String &item);
	const std::vector<std::vector<Link>> &chains(const godot::String &item);
	void collect_chains(draw::Clock *node, std::vector<Link> &path, const godot::String &item, std::vector<std::vector<Link>> &out);
	godot::Transform2D base_xf();
	State item_state(const godot::String &item, bool vis);
	void flatten_live(draw::Clock &node, const godot::Transform2D &xf, const godot::Color &color, bool items, const godot::String &skip,
			bool under_item, std::vector<draw::Quad> &out);
	std::shared_ptr<Layout> layout(LabelCache &c, const godot::String &font, const godot::String &text, const godot::Rect2 &box, int64_t align);
	void emit(godot::Array &ops, draw::Part &p, int64_t batch, const godot::Array &view, uintptr_t vid);
};
