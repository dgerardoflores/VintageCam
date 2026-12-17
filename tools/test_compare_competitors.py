import csv
import json
import tempfile
import unittest
from pathlib import Path
from compare_competitors import load_votes, report


class ComparisonTest(unittest.TestCase):
    def test_scoring_and_dataset_guard(self):
        with tempfile.TemporaryDirectory() as tmp:
            p = Path(tmp)
            pairs = []
            for person, dataset in (("p1", "same"), ("p2", "same"), ("p3", "other")):
                key = p / (person + ".json")
                vote = p / (person + ".csv")
                key.write_text(json.dumps({"participant": person, "dataset": dataset, "trials": {
                    person+"a": {"scene": "s1", "competitor": "vsco", "left": "vintage"},
                    person+"b": {"scene": "s2", "competitor": "lightroom", "left": "lightroom"}}}))
                with vote.open("w", newline="") as f:
                    writer = csv.writer(f)
                    writer.writerow(["trial", "choice"])
                    writer.writerow([person+"a", "left"])
                    writer.writerow([person+"b", "tie"])
                pairs.append((key, vote))
            result = report(load_votes(pairs[:2]))
            self.assertEqual(result["vsco"]["vintage_score"], 1)
            self.assertEqual(result["lightroom"]["vintage_score"], .5)
            with self.assertRaises(ValueError):
                load_votes(pairs)


if __name__ == "__main__":
    unittest.main()
