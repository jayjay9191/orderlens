///|
#derive(FromJson)
priv struct Input {
  before : Array[String]
  after : Array[String]
}

///|
fn[T : @json.FromJson] decode(input : String, count : Int32) -> T? {
  let data = @json.parse(input, reject_duplicate_keys=true) catch {
    _ => return None
  }
  guard data is Object(fields) && fields.length() == count else { return None }
  Some(@json.from_json(data) catch { _ => return None })
}

///|
#export_name("run")
pub fn run(input : String) -> String {
  compare_input(input, false)
}

///|
#export_name("compare_tree")
pub fn compare_tree(input : String) -> String {
  compare_input(input, true)
}

///|
fn compare_input(input : String, tree_domain : Bool) -> String {
  let request : Input? = decode(input, 2)
  guard request is Some(req) else { return "null" }
  @json.to_json(@lib.compare(req.before, req.after, tree_domain~)).stringify()
}

///|
#derive(FromJson)
priv struct Inventory {
  before : Array[String]
  after : Array[String]
  paths : Array[String]
}

///|
#export_name("manifest")
pub fn manifest(input : String) -> String {
  let request : Inventory? = decode(input, 3)
  guard request is Some(req) else { return "null" }
  guard @lib.audit(req.before, req.after, req.paths) is Some(r) else {
    return "null"
  }
  @json.to_json(r).stringify()
}

///|
#export_name("tree")
pub fn tree(input : String) -> String {
  let request : Inventory? = decode(input, 3)
  guard request is Some(req) else { return "null" }
  match @lib.audit_tree(req.before, req.after, req.paths) {
    Ok(r) => @json.to_json(r).stringify()
    Err(e) => @json.to_json(e).stringify()
  }
}

///|
#export_name("gitignore")
pub fn gitignore(input : String) -> String {
  let request : Inventory? = decode(input, 3)
  guard request is Some(req) else { return "null" }
  match @lib.audit_gitignore(req.before, req.after, req.paths) {
    Ok(r) => @json.to_json(r).stringify()
    Err(e) => @json.to_json(e).stringify()
  }
}
