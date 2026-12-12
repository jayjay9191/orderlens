///|
#derive(FromJson)
priv struct Input {
  before : Array[String]
  after : Array[String]
}

///|
pub fn run(input : String) -> String {
  let req : Input = @json.from_json(
    @json.parse(input, reject_duplicate_keys=true),
  ) catch {
    _ => return "null"
  }
  @json.to_json(@lib.compare(req.before, req.after)).stringify()
}
