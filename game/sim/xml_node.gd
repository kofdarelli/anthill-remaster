## Read access to the converted XML files in data/xml (tools/convert_xml.py writes each element as
## {"tag", "attrs": [[name, value], ...], "text", "children"}).
class_name XmlNode
extends RefCounted

var tag: String = ""
var text: String = ""
var attrs: Dictionary = {}
var children: Array[XmlNode] = []


static func from_dict(d: Dictionary) -> XmlNode:
	var n := XmlNode.new()
	n.tag = d.get("tag", "")
	n.text = String(d.get("text", "")).strip_edges()
	for pair in d.get("attrs", []):
		n.attrs[pair[0]] = pair[1]
	for c in d.get("children", []):
		n.children.append(XmlNode.from_dict(c))
	return n


static func load_json(path: String) -> XmlNode:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("cannot open " + path)
		return null
	var d: Dictionary = JSON.parse_string(f.get_as_text())
	return XmlNode.from_dict(d["root"])


func child(name: String) -> XmlNode:
	for c in children:
		if c.tag == name:
			return c
	return null


func all(name: String) -> Array[XmlNode]:
	var out: Array[XmlNode] = []
	for c in children:
		if c.tag == name:
			out.append(c)
	return out


## Text of a child element, or the default when it is missing.
func value(name: String, default: String = "") -> String:
	var c := child(name)
	return c.text if c != null else default


func attr(name: String, default: String = "") -> String:
	return attrs.get(name, default)
