///|
fn main {
  let a = ["-build/**", "+**"]
  let b = ["+**", "-build/**"]
  println(@json.to_json(@lib.compare(a, b)).stringify())
}
