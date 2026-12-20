/**
Use $(TT import dstan;) to compile a Stan model, run inference and read the results in D.

$(UL
    $(LI $(LINK2 compile.html, dstan.compile) builds model libraries with TinyStan.)
    $(LI $(LINK2 input.html, dstan.input) converts D data and initial values to Stan JSON.)
    $(LI $(LINK2 model.html, dstan.model) loads a model and configures NUTS, optimization, Laplace and Pathfinder.)
    $(LI $(LINK2 result.html, dstan.result) re-exports DPosterior’s $(TT Draws) and provides optimizer results and adaptation output.)
)
*/
module dstan;
public import dstan.compile;
public import dstan.input;
public import dstan.model;
public import dstan.result;
