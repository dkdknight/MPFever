# Scenario rmorder (0.9.13, #658)

## CHANGELOG entry (section 0.9.13)

  - TEST (#658): autotest scenario "rmorder": a road of 5 pieces, then one build that takes 4 of them away and joins the rest
    with one new piece, its removed nodes named in descending ids (the shape of a removal the bulldozer joins again, replayed by
    the tool's own proposal). A replaying game now also logs "native street: removal nodes tool {...} engine {...}" for a build
    that takes several nodes away, and "native street: removed in the tool's order: N node(s) and M segment(s)".

## Run

queue entry: {"name":"rmorder","scenario":"rmorder","save":"Test Gameplay","seconds":300,"env":{"MPFEVER_RINGDUMPAT":"2,3,4,5,6,8,10"}}
control:     the same with "MPFEVER_RMORDER":"0"

Rings: python ordcmp.py <run>/Host-*/drift_<N>_ops.txt <run>/Client-*/drift_<N>_ops.txt  (first check N after the "BUILT at t=" line)
