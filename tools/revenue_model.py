"""Illustrative cohort economics. Prices and rates are assumptions."""
import argparse


def estimate(installs, conversion, price, fee, refunds, acquisition, operating):
    if installs < 0 or min(price, acquisition, operating) < 0:
        raise ValueError("Amounts must be nonnegative")
    if not all(0 <= rate <= 1 for rate in (conversion, fee, refunds)):
        raise ValueError("Rates must be between 0 and 1")
    purchases = installs * conversion
    gross = purchases * price
    net = gross * (1 - fee) * (1 - refunds)
    return purchases, gross, net, net - acquisition - operating


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--installs", type=int, default=10000)
    parser.add_argument("--conversion", type=float, default=0.02)
    parser.add_argument("--price", type=float, default=24.99)
    parser.add_argument("--fee", type=float, default=0.15)
    parser.add_argument("--refunds", type=float, default=0.03)
    parser.add_argument("--acquisition", type=float, default=0)
    parser.add_argument("--operating", type=float, default=0)
    args = parser.parse_args()
    purchases, gross, net, contribution = estimate(**vars(args))
    print(f"Compras esperadas {purchases:.1f}")
    print(f"Bruto USD {gross:.2f}")
    print(f"Neto estimado USD {net:.2f}")
    print(f"Contribución USD {contribution:.2f}")
