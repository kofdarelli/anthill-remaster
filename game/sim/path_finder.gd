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


## QuadNode::Lookup: descend by the node centres (x < cx, then y < cy; strict comparisons).
func lookup(x: float, y: float) -> Dictionary:
	var n: Dictionary = nodes[0]
	while n.has("kids"):
		var k: Array = n.kids
		if x < n.c[0]:
			n = nodes[k[0]] if y < n.c[1] else nodes[k[2]]
		else:
			n = nodes[k[1]] if y < n.c[1] else nodes[k[3]]
	return n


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
		dx = F32.sub(g[0], x)
		dy = F32.sub(g[1], y)
	var l := F32.sqrt32(F32.mla(F32.mul(dx, dx), dy, dy))
	if l <= 0.0:
		return Vector2(1.0, 0.0)
	var nx := F32.div(dx, l)
	var ny := F32.div(dy, l)
	if nx == 0.0 and ny == 0.0:
		return Vector2(1.0, 0.0)
	return Vector2(nx, ny)


## PathFinder::GetDirectionIfOverlapped: null when the point is in an open leaf.
func direction_if_overlapped(x: float, y: float, goal: int) -> Variant:
	var n := lookup(x, y)
	if n.blocked == 0:
		return null
	return direction_internal(x, y, n, goal)
