///|
#derive(FromJson)
priv struct Input {
  before : Array[String]
  after : Array[String]
}

///|
fn decode(input : String) -> Input? {
  let data = @json.parse(input, reject_duplicate_keys=true) catch {
    _ => return None
  }
  guard data is Object(fields) && fields.length() == 2 else { return None }
  Some(@json.from_json(data) catch { _ => return None })
}

///|
pub fn run(input : String) -> String {
  guard decode(input) is Some(req) else { return "null" }
  @json.to_json(@lib.compare(req.before, req.after)).stringify()
}
