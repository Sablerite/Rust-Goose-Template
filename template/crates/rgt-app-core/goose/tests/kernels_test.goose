// Checks for the Goose code, run by Goose alone (`just test-goose`).
// A failed assert prints its line and makes the run exit with status 1.
import kernels from "../kernels";

fn main() {
    assert(kernels::count_primes(1) == 0);
    assert(kernels::count_primes(2) == 1);
    assert(kernels::count_primes(100) == 25);
    assert(kernels::count_primes(1_000_000) == 78_498);

    var y: f64[>..] = [1.0, 2.0, 3.0];
    var x: f64[>..] = [10.0, 20.0, 30.0];
    kernels::saxpy(y, x, 0.5);
    assert(y[0] == 6.0 && y[1] == 12.0 && y[2] == 18.0);

    var xs: f64[>..] = [3.0, -1.5, 4.5];
    let s = kernels::summary(xs);
    assert(s.count == 3 && s.min == -1.5 && s.max == 4.5 && s.mean == 2.0);

    // Longer than one group of lanes, with a remainder.
    var long: f64[>..] = [];
    for i in 21 { long.push(i - 4.0); }
    let l = kernels::summary(long);
    assert(l.count == 21 && l.min == -4.0 && l.max == 16.0 && l.mean == 6.0);

    // The totals carry over from one call to the next.
    var t = kernels::Totals { count: 0, sum: 0.0 };
    kernels::accumulate(t, xs);
    kernels::accumulate(t, xs);
    assert(t.count == 6 && t.sum == 12.0);

    print("kernels: ok");
}
