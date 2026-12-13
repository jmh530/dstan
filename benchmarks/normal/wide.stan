data {
  real mu;
  int<lower=1> extra;
}
parameters {
  real theta;
}
model {
  theta ~ normal(mu, 1);
}
generated quantities {
  vector[extra] copies = rep_vector(theta, extra);
}
