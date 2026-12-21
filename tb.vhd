-- testbench.vhd : self-checking test bench for fir12   (top entity: tb_fir12)
--
-- Two filter instances are tested side by side with the same input:
--   DUT A : default low-pass coefficients (symmetric)
--   DUT B : asymmetric "extreme" coefficients, including -32768 and 32767,
--           so a reversed or misplaced tap cannot go unnoticed
--
-- Checks
--   1. Every output of both DUTs is compared, sample by sample, with an
--      independent DIRECT-FORM reference model (input history + loop of
--      multiply-accumulates), which is structurally different from the
--      transposed-form design.
--   2. out_valid must follow in_valid with exactly 1 cycle of latency.
--   3. Explicit impulse-response check: the output must reproduce the
--      coefficients in order.
--   4. Step response settles to amplitude * sum(h).
--
-- Test phases: impulse, step, full-scale (overflow), alternating full-scale,
-- sine waves, random data with random gaps in in_valid, and a reset in the
-- middle of a data stream.
--
-- Plain VHDL-93 (no special simulator options). For waveforms in EDA
-- Playground tick "Open EPWave after run" and add run option --vcd=dump.vcd
--------------------------------------------------------------------------------
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;
use work.fir_pkg.all;

entity tb_fir12 is
end entity tb_fir12;

architecture sim of tb_fir12 is

  constant DATA_W : positive := 16;
  constant COEF_W : positive := 16;
  constant OUT_W  : positive := DATA_W + COEF_W + 4;
  constant T_CLK  : time     := 10 ns;

  constant EXTREME_COEFS : coef_array_t :=
    (32767, -32768, 1, -1, 0, 12345, -23456, 100, -7, 32767, -32768, 2);

  signal clk      : std_logic := '0';
  signal running  : boolean   := true;
  signal rst      : std_logic := '1';
  signal in_valid : std_logic := '0';
  signal x_in     : signed(DATA_W - 1 downto 0) := (others => '0');

  signal a_valid, b_valid : std_logic;
  signal a_y, b_y         : signed(OUT_W - 1 downto 0);

  -- shared between stimulus and checker
  signal phase       : integer := 0;
  signal check_count : natural := 0;
  signal error_count : natural := 0;

  type hist_t is array (0 to N_TAPS - 1) of signed(DATA_W - 1 downto 0);

  -- Direct-form reference: y = sum h(k) * x[n-k]
  function reference(h : coef_array_t; hist : hist_t) return signed is
    variable acc : signed(OUT_W - 1 downto 0) := (others => '0');
  begin
    for k in 0 to N_TAPS - 1 loop
      acc := acc + resize(hist(k) * to_signed(h(k), COEF_W), OUT_W);
    end loop;
    return acc;
  end function;

  function hex(v : signed) return string is
    constant DIGITS : string(1 to 16) := "0123456789ABCDEF";
    constant N      : natural := (v'length + 3) / 4;
    variable u      : unsigned(4 * N - 1 downto 0);
    variable s      : string(1 to N);
  begin
    u := unsigned(resize(v, 4 * N));
    for i in 0 to N - 1 loop
      s(N - i) := DIGITS(to_integer(u(4 * i + 3 downto 4 * i)) + 1);
    end loop;
    return "0x" & s;
  end function;

  function phase_name(p : integer) return string is
  begin
    case p is
      when 1      => return "impulse";
      when 2      => return "step";
      when 3      => return "full-scale";
      when 4      => return "alternating full-scale";
      when 5      => return "sine";
      when 6      => return "random with gaps";
      when 7      => return "mid-stream reset";
      when others => return "idle";
    end case;
  end function;

begin

  clk <= not clk after T_CLK / 2 when running else '0';

  dut_a : entity work.fir12
    generic map (G_DATA_W => DATA_W, G_COEF_W => COEF_W, G_COEFS => LOWPASS_COEFS)
    port map (clk => clk, rst => rst, in_valid => in_valid, x_in => x_in,
              out_valid => a_valid, y_out => a_y);

  dut_b : entity work.fir12
    generic map (G_DATA_W => DATA_W, G_COEF_W => COEF_W, G_COEFS => EXTREME_COEFS)
    port map (clk => clk, rst => rst, in_valid => in_valid, x_in => x_in,
              out_valid => b_valid, y_out => b_y);

  ------------------------------------------------------------------------------
  -- Checker: reference model + compare on every clock
  ------------------------------------------------------------------------------
  checker : process
    variable hist      : hist_t := (others => (others => '0'));
    variable exp_valid : std_logic := '0';
    variable exp_a     : signed(OUT_W - 1 downto 0) := (others => '0');
    variable exp_b     : signed(OUT_W - 1 downto 0) := (others => '0');
    variable checks    : natural := 0;
    variable errors    : natural := 0;

    procedure compare(name : string; got_v : std_logic; got_y, exp_y : signed) is
    begin
      if got_v /= exp_valid then
        errors := errors + 1;
        report "[" & phase_name(phase) & "] " & name & ": out_valid = "
               & std_logic'image(got_v) & ", expected "
               & std_logic'image(exp_valid) severity error;
      elsif exp_valid = '1' then
        checks := checks + 1;
        if got_y /= exp_y then
          errors := errors + 1;
          report "[" & phase_name(phase) & "] " & name & ": y_out = "
                 & hex(got_y) & ", expected " & hex(exp_y) severity error;
        end if;
      end if;
    end procedure;

  begin
    wait until rising_edge(clk);
    -- Signals read here hold their pre-edge values, so the outputs belong to
    -- the sample accepted on the PREVIOUS edge.
    compare("DUT A (low-pass)", a_valid, a_y, exp_a);
    compare("DUT B (extreme) ", b_valid, b_y, exp_b);

    -- Predict what the DUTs will output after this edge
    if rst = '1' then
      hist      := (others => (others => '0'));
      exp_valid := '0';
      exp_a     := (others => '0');
      exp_b     := (others => '0');
    else
      exp_valid := in_valid;
      if in_valid = '1' then
        for k in N_TAPS - 1 downto 1 loop
          hist(k) := hist(k - 1);
        end loop;
        hist(0) := x_in;
        exp_a := reference(LOWPASS_COEFS, hist);
        exp_b := reference(EXTREME_COEFS, hist);
      end if;
    end if;

    check_count <= checks;
    error_count <= errors;
  end process;

  ------------------------------------------------------------------------------
  -- Stimulus
  ------------------------------------------------------------------------------
  stimulus : process
    variable seed1, seed2 : positive := 12345;
    variable r            : real;
    variable direct_err   : natural := 0;
    variable direct_n     : natural := 0;
    variable sum_a, sum_b : integer := 0;

    procedure send(v : integer) is      -- one valid sample
    begin
      x_in     <= to_signed(v, DATA_W);
      in_valid <= '1';
      wait until rising_edge(clk);
    end procedure;

    procedure idle(n : natural) is      -- n cycles without a valid sample
    begin
      in_valid <= '0';
      x_in     <= (others => '0');
      for i in 1 to n loop
        wait until rising_edge(clk);
      end loop;
    end procedure;

    procedure expect_direct(name : string; got, exp : signed) is
    begin
      direct_n := direct_n + 1;
      if got /= exp then
        direct_err := direct_err + 1;
        report "[direct check] " & name & ": got " & hex(got)
               & ", expected " & hex(exp) severity error;
      end if;
    end procedure;

    impure function rand_int(lo, hi : integer) return integer is
    begin
      uniform(seed1, seed2, r);
      return lo + integer(floor(r * real(hi - lo + 1)));
    end function;

  begin
    -- Reset
    rst <= '1';
    idle(3);
    rst <= '0';
    idle(2);

    -- 1. Impulse: output must be h(0), h(1), ..., h(11), then zero
    phase <= 1;
    for k in 0 to N_TAPS + 3 loop
      if k = 0 then send(1); else send(0); end if;
      wait for 1 ns;                    -- output for sample k is now valid
      if k < N_TAPS then
        expect_direct("DUT A impulse tap " & integer'image(k), a_y,
                      to_signed(LOWPASS_COEFS(k), OUT_W));
        expect_direct("DUT B impulse tap " & integer'image(k), b_y,
                      to_signed(EXTREME_COEFS(k), OUT_W));
      else
        expect_direct("DUT A impulse tail", a_y, to_signed(0, OUT_W));
        expect_direct("DUT B impulse tail", b_y, to_signed(0, OUT_W));
      end if;
    end loop;

    -- 2. Step: after N_TAPS samples the output is 1000 * sum(h)
    phase <= 2;
    sum_a := 0; sum_b := 0;
    for k in 0 to N_TAPS - 1 loop
      sum_a := sum_a + LOWPASS_COEFS(k);
      sum_b := sum_b + EXTREME_COEFS(k);
    end loop;
    for k in 1 to 2 * N_TAPS loop
      send(1000);
    end loop;
    wait for 1 ns;
    expect_direct("DUT A step settle", a_y, to_signed(1000 * sum_a, OUT_W));
    expect_direct("DUT B step settle", b_y, to_signed(1000 * sum_b, OUT_W));
    report "Step response: DUT A settled at " & integer'image(to_integer(a_y))
           & " (= 1000 * 2^15, DC gain 1.0)";

    -- 3. Full-scale: worst-case growth must not overflow
    phase <= 3;
    for k in 1 to 2 * N_TAPS loop send(-32768); end loop;
    for k in 1 to 2 * N_TAPS loop send(32767);  end loop;

    -- 4. Alternating full scale (maximises |sum| for mixed-sign taps)
    phase <= 4;
    for k in 1 to 4 * N_TAPS loop
      if k mod 2 = 0 then send(32767); else send(-32768); end if;
    end loop;
    -- worst case for DUT B: input signs matching the coefficient signs
    for rep in 1 to 3 loop
      for k in N_TAPS - 1 downto 0 loop
        if EXTREME_COEFS(k) < 0 then send(-32768); else send(32767); end if;
      end loop;
    end loop;

    -- 5. Sine waves: low frequency (passband) and high frequency (stopband)
    phase <= 5;
    for n in 0 to 199 loop
      send(integer(round(20000.0 * sin(2.0 * MATH_PI * 0.03 * real(n)))));
    end loop;
    for n in 0 to 199 loop
      send(integer(round(20000.0 * sin(2.0 * MATH_PI * 0.40 * real(n)))));
    end loop;

    -- 6. Random samples with random gaps in in_valid
    phase <= 6;
    for n in 1 to 3000 loop
      if rand_int(0, 9) < 3 then
        idle(rand_int(1, 3));
      end if;
      send(rand_int(-32768, 32767));
    end loop;

    -- 7. Reset in the middle of a stream: state must be cleared
    phase <= 7;
    for n in 1 to 20 loop send(rand_int(-32768, 32767)); end loop;
    rst <= '1';
    send(rand_int(-32768, 32767));      -- sample presented during reset
    send(rand_int(-32768, 32767));
    rst <= '0';
    for n in 1 to 50 loop send(rand_int(-32768, 32767)); end loop;

    -- Drain and finish
    phase <= 0;
    idle(5);
    running <= false;
    wait for 1 ns;

    report "Checked " & integer'image(check_count) & " outputs against the "
           & "reference model, " & integer'image(direct_n)
           & " direct checks";
    assert error_count = 0 and direct_err = 0
      report "TEST FAILED: " & integer'image(error_count) & " reference mismatches, "
             & integer'image(direct_err) & " direct-check errors"
      severity failure;
    report "TEST PASSED";
    wait;
  end process;

end architecture sim;
