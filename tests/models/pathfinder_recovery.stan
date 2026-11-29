data {
  real trigger;
}
parameters {
  real x;
}
model {
  x ~ std_normal();
}
generated quantities {
  real y = x;
  if (abs(x - trigger) < 1e-12) reject("generated quantity failed");
}
