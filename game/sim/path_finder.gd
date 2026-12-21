## imf::PathFinder: a quadtree over the level whose leaves are open or blocked (overlapped by an obstacle
## polygon or outside the playable area), with, for blocked leaves, the way out towards each goal.
##
## The tree is read from data/levels/<level>.json ("pathfinder_tree", exported from the original after
## PathFinder::Init and GenerateDirectionsToGoals; evidence B). Building it here from the polygons
## (QuadNode::Partition / TestQuad and the neighbour search) is still to be ported.
class_name PathFinder
extends RefCounted

var nodes: Array = []  # [{c: [x, y], blocked, kids?: [4 indices], dirs?: {goal: [dx, dy]}}]
var goals: Dictionary = {}  # goal index -> [x, y]
## The tree's descent in packed arrays (each node's centre and its four kids, -1 for a leaf), and the last point looked
## up with its leaf (creeps ask for the same point several times in an update). The tree never changes.
var _cx := PackedFloat64Array()
var _cy := PackedFloat64Array()
var _kids := PackedInt32Array()  # 4 per node
var _last_x := NAN
var _last_y := NAN
var _last_node: Dictionary = {}
var _f := PackedFloat32Array([0.0])


func _init(tree: Dictionary) -> void:
	nodes = tree.get("nodes", [])
	for k in tree.get("goals", {}):
		goals[int(k)] = tree.goals[k]
	for n in nodes:
		if n.has("dirs"):
			var d := {}
			for k in n.dirs:
				d[int(k)] = n.dirs[k]
			n.dirs = d
	for n in nodes:
		_cx.append(float(n.c[0]) if n.has("kids") else 0.0)
		_cy.append(float(n.c[1]) if n.has("kids") else 0.0)
		if n.has("kids"):
			for k in 4:
				_kids.append(int(n.kids[k]))
		else:
			_kids.append_array([-1, -1, -1, -1])


## QuadNode::Lookup: descend by the node centres (x < cx, then y < cy; strict comparisons).
func lookup(x: float, y: float) -> Dictionary:
	if x == _last_x and y == _last_y:
		return _last_node
	var i := 0
	while _kids[i * 4] >= 0:
		if x < _cx[i]:
			i = _kids[i * 4] if y < _cy[i] else _kids[i * 4 + 2]
		else:
			i = _kids[i * 4 + 1] if y < _cy[i] else _kids[i * 4 + 3]
	_last_x = x
	_last_y = y
	_last_node = nodes[i]
	return _last_node


func is_overlapped(x: float, y: float) -> bool:
	return lookup(x, y).blocked != 0


## PathFinder::GetDirectionInternal: the leaf's stored way out for this goal, or else straight to the goal;
## normalised; (1, 0) when that is zero.
func direction_internal(x: float, y: float, node: Dictionary, goal: int) -> Vector2:
	var dx := 0.0
	var dy := 0.0
	var have := false
	if node.has("dirs") and node.dirs.has(goal):
		dx = node.dirs[goal][0]
		dy = node.dirs[goal][1]
		have = dx != 0.0 or dy != 0.0
	if not have:
		var g: Array = goals.get(goal, [x, y])
		_f[0] = g[0] - x
		dx = _f[0]
		_f[0] = g[1] - y
		dy = _f[0]
	_f[0] = dx * dx
	var dxx := _f[0]
	_f[0] = dy * dy
	_f[0] = dxx + _f[0]
	_f[0] = sqrt(_f[0])
	var l := _f[0]
	if l <= 0.0:
		return Vector2(1.0, 0.0)
	_f[0] = dx / l
	var nx := _f[0]
	_f[0] = dy / l
	var ny := _f[0]
	if nx == 0.0 and ny == 0.0:
		return Vector2(1.0, 0.0)
	return Vector2(nx, ny)


## PathFinder::GetDirectionIfOverlapped: null when the point is in an open leaf.
func direction_if_overlapped(x: float, y: float, goal: int) -> Variant:
	var n := lookup(x, y)
	if n.blocked == 0:
		return null
	return direction_internal(x, y, n, goal)
