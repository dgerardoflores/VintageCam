import unittest
from revenue_model import estimate


class RevenueModelTest(unittest.TestCase):
    def test_example(self):
        purchases, gross, net, contribution = estimate(10000, .02, 24.99, .15, .03, 1000, 100)
        self.assertEqual(purchases, 200)
        self.assertAlmostEqual(gross, 4998)
        self.assertAlmostEqual(net, 4120.851)
        self.assertAlmostEqual(contribution, 3020.851)

    def test_invalid_rates(self):
        with self.assertRaises(ValueError):
            estimate(100, 2, 10, .15, 0, 0, 0)


if __name__ == "__main__":
    unittest.main()
