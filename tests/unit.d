module dstan_unit;

import dstan;

@safe unittest
{
    import posterior : summarizeDraws;
    import posterior.result : SharedDraws = Draws;

    static assert(is(Draws == SharedDraws));
    auto fit = Draws([99., 1, 3, 98, 5, 7], ["theta"], [2, 3, 1], 1);
    assert(summarizeDraws(fit["theta"]).mean == 4);
    assert(fit.warmup["theta"][1][0] == 98);
    assert(&fit["theta"][1][0] == &fit.values[4]);
    assert(fit[1, 1, "theta"] == fit.posteriorColumn(1, "theta").front);
}

@safe unittest
{
    static auto retainedVariable() @safe
    {
        auto result = Draws([99., 1, 2], ["theta"], [1, 3, 1], 1);
        return result.select("theta")["theta"];
    }

    auto theta = retainedVariable();
    assert(theta[0][0] == 1 && theta[0][1] == 2);

    double[3] buffer = [99, 1, 2];
    immutable string[1] names = ["theta"];
    auto borrowed = Draws(buffer[], names[], [1, 3, 1], 1);
    auto column = borrowed.posteriorColumn(0, "theta");
    column.front = 7;
    assert(&borrowed["theta"][0][0] == &buffer[1]);
    assert(borrowed["theta"][0][0] == 7);
    const frozen = borrowed;
    static assert(!__traits(compiles, frozen.posteriorColumn(0, "theta").front = 0));
}

void main() {}
