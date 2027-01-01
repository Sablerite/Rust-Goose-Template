// Replaces the add-on's lib.goose during the self-test: one export for every
// way a value can cross, and one for each way a check can fail.

struct Stats { count: u32, mean: f64, type_g: i32 }

var calls = 0;

export fn add(a: i64, b: i64) -> i64 { return a + b }
export fn flip(b: bool) -> bool { return !b }
export "named_in_c" fn half(x: f32) -> f32 { return x / 2.0 }
export fn mass_g(x: f64) -> f64 { return x }
export fn scale(
    y: f64[:], // written
    x: const f64[:],
    by: f64,
) {
    assert(x.len == y.len);
    for i in y.len { y[i] = x[i] * by; }
}
export fn stats(xs: const f64[:]) -> Stats {
    assert(xs.len > 0);
    var total = 0.0;
    for x in xs { total += x; }
    return Stats { count: xs.len as! u32, mean: total / xs.len, type_g: -1 }
}
export fn mean_of(s: const Stats&) -> f64 { return s.mean }
export fn by_value(s: Stats) -> u32 { return s.count }
export fn bump(s: Stats&) { s.count += 1; }
export fn total_count(all: const Stats[:]) -> i64 {
    var n = 0;
    for s in all { n += s.count; }
    return n
}
export fn text() -> const u8[:] { return "Hello" }
export fn part(s: const u8[:]) -> const u8[:] { return s[1..] }
export fn nothing() -> const u8[:] { return "" }
export fn count_calls() -> i64 { calls += 1; return calls }
export fn item(xs: const i64[:], i: i64) -> i64 { return xs[i] }
export fn divide(a: i64, b: i64) -> i64 { return a / b }
export fn squares(out: i64[:]) {
    par for i in out.len { out[i] = i * i; }
}
