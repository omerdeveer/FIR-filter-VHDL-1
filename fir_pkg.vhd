library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

package fir_pkg is
  constant N_TAPS : positive := 12;
  type coef_array_t is array (0 to N_TAPS - 1) of integer;

  constant LOWPASS_COEFS : coef_array_t :=
    (89, -207, -93, 0, 528, 1957, 1957, 528, 0, -93, -207, 89);
end package fir_pkg;
