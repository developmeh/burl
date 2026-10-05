# The folds' step definitions, one file per fold beside this one,
# required by glob from `features_spec.cr`. Each registers its steps with
# `FeatureSteps.renderer_step`, computes its fold lazily from the World's
# diagram, and names everything it adds after its fold (`activation_`,
# `group_`, `numbering_`): a reopened `World` silently replaces a
# same-named property.
