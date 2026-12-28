import unittest
from datetime import datetime, timezone
from prune_twinpanel_artifacts import planned_deletions, NAMES

class CleanupTest(unittest.TestCase):
    def test_retains_newest_five_and_branch_latest_and_active_and_reports(self):
        name=sorted(NAMES)[0]
        rows=[{"id":i,"name":name,"created_at":f"2026-11-{i:02d}T00:00:00Z",
               "workflow_run":{"id":i,"head_branch":"old" if i==1 else "main"}}
              for i in range(1,11)]
        rows.append({"id":11,"name":"Security report","created_at":"2026-11-01T00:00:00Z","workflow_run":{"id":11,"head_branch":"main"}})
        result=planned_deletions(rows,{2},datetime(2026,12,21,tzinfo=timezone.utc))
        self.assertEqual({r["id"] for r in result},{3,4,5})
if __name__=="__main__":
    unittest.main()
