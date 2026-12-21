library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.fir_pkg.all;

entity fir12 is
  generic (
    G_DATA_W : positive     := 16;
    G_COEF_W : positive     := 16;
    G_COEFS  : coef_array_t := LOWPASS_COEFS
  );
  port (
    clk       : in  std_logic;
    rst       : in  std_logic;
    in_valid  : in  std_logic;
    x_in      : in  signed(G_DATA_W - 1 downto 0);
    out_valid : out std_logic;
    y_out     : out signed(G_DATA_W + G_COEF_W + 3 downto 0)
  );
end entity fir12;

architecture rtl of fir12 is

  constant PROD_W : positive := G_DATA_W + G_COEF_W;
  constant ACC_W  : positive := PROD_W + 4;

  type prod_array_t is array (0 to N_TAPS - 1) of signed(PROD_W - 1 downto 0);
  type acc_array_t  is array (1 to N_TAPS - 1) of signed(ACC_W - 1 downto 0);

  signal prod  : prod_array_t;
  signal state : acc_array_t := (others => (others => '0'));
  signal y_reg : signed(ACC_W - 1 downto 0) := (others => '0');
  signal v_reg : std_logic := '0';

begin

  -- Catch coefficients that do not fit the chosen coefficient width
  coef_check : process
  begin
    for k in 0 to N_TAPS - 1 loop
      assert G_COEFS(k) >= -(2 ** (G_COEF_W - 1)) and
             G_COEFS(k) <= 2 ** (G_COEF_W - 1) - 1
        report "fir12: coefficient " & integer'image(k) & " = "
               & integer'image(G_COEFS(k)) & " does not fit in "
               & integer'image(G_COEF_W) & " bits"
        severity failure;
    end loop;
    wait;
  end process;

  -- Every tap multiplies the CURRENT input sample by its coefficient
  products : for k in 0 to N_TAPS - 1 generate
    prod(k) <= x_in * to_signed(G_COEFS(k), G_COEF_W);
  end generate;

  -- Transposed delay line at sample N-1:
  --   s(N-1)     <= h(N-1)*x
  
  process (clk)
  begin
    if rising_edge(clk) then
      if rst = '1' then
        state <= (others => (others => '0'));
        y_reg <= (others => '0');
        v_reg <= '0';
      else
        v_reg <= in_valid;
        if in_valid = '1' then
          y_reg <= resize(prod(0), ACC_W) + state(1);
          for k in 1 to N_TAPS - 2 loop
            state(k) <= resize(prod(k), ACC_W) + state(k + 1);
          end loop;
          state(N_TAPS - 1) <= resize(prod(N_TAPS - 1), ACC_W);
        end if;
      end if;
    end if;
  end process;

  y_out     <= y_reg;
  out_valid <= v_reg;

end architecture rtl;
