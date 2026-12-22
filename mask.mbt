///|
const RULE_LIMIT : Int32 = 256

///|
/// Absolute rule IDs in first-match order. Keep a fixed width so that
/// complements and side projections never depend on the current split.
#derive(Eq, Hash)
priv struct RuleMask {
  a : UInt64
  b : UInt64
  c : UInt64
  d : UInt64
}

///|
let empty_mask : RuleMask = { a: 0UL, b: 0UL, c: 0UL, d: 0UL, }

///|
fn rule_bit(i : Int32) -> RuleMask {
  let bit = 1UL << (i & 63)
  match i >> 6 {
    0 => { ..empty_mask, a: bit, }
    1 => { ..empty_mask, b: bit, }
    2 => { ..empty_mask, c: bit, }
    _ => { ..empty_mask, d: bit, }
  }
}

///|
fn before_bits(split : Int32) -> RuleMask {
  fn low(n : Int32) {
    if n <= 0 {
      0UL
    } else if n >= 64 {
      0UL.lnot()
    } else {
      (1UL << n) - 1UL
    }
  }
  {
    a: low(split),
    b: low(split - 64),
    c: low(split - 128),
    d: low(split - 192),
  }
}

///|
fn RuleMask::ctz(self : RuleMask) -> Int32 {
  if self.a != 0UL {
    self.a.ctz()
  } else if self.b != 0UL {
    64 + self.b.ctz()
  } else if self.c != 0UL {
    128 + self.c.ctz()
  } else {
    192 + self.d.ctz()
  }
}

///|
fn RuleMask::last(self : RuleMask) -> Int32 {
  if self.d != 0UL {
    255 - self.d.clz()
  } else if self.c != 0UL {
    191 - self.c.clz()
  } else if self.b != 0UL {
    127 - self.b.clz()
  } else {
    63 - self.a.clz()
  }
}

///|
fn RuleMask::drop_first(self : RuleMask) -> RuleMask {
  self ^ rule_bit(self.ctz())
}

///|
fn RuleMask::popcnt(self : RuleMask) -> Int32 {
  self.a.popcnt() + self.b.popcnt() + self.c.popcnt() + self.d.popcnt()
}

///|
fn RuleMask::lnot(self : RuleMask) -> RuleMask {
  { a: self.a.lnot(), b: self.b.lnot(), c: self.c.lnot(), d: self.d.lnot(), }
}

///|
impl BitAnd for RuleMask with fn land(self, other) {
  {
    a: self.a & other.a,
    b: self.b & other.b,
    c: self.c & other.c,
    d: self.d & other.d,
  }
}

///|
impl BitOr for RuleMask with fn lor(self, other) {
  {
    a: self.a | other.a,
    b: self.b | other.b,
    c: self.c | other.c,
    d: self.d | other.d,
  }
}

///|
impl BitXOr for RuleMask with fn lxor(self, other) {
  {
    a: self.a ^ other.a,
    b: self.b ^ other.b,
    c: self.c ^ other.c,
    d: self.d ^ other.d,
  }
}
