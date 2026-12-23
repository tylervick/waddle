# Recorded runs for `Scripts/test-rerun-unacquired-jobs.sh`

Each directory is what the GitHub API answered, on 2026-12-23, for one attempt
of a real run of this repository, cut down to the fields a person would read:

| Directory | Run, attempt | What happened |
|---|---|---|
| `never-acquired` | UI Tests 51185919890, 1 | "Build for UI tests" got no runner in 25 minutes |
| `never-acquired-archive` | CI 50108022596, 1 | the TestFlight archive job got no runner; the gate had said ship (left, not re-run) |
| `time-limit` | UI Tests 50804582669, 1 | two shards passed 2h15m, two more failed |
| `concurrency-cancel` | CI 51226471708, 1 | a newer push cancelled the run; three jobs were still queued |
| `human-cancel` | UI Tests 50711693951, 1 | the owner cancelled the run while its job was queued |
| `real-failure` | UI Tests 51231120928, 2 | `xcodebuild` exit 65 |
| `attempt-limit` | CI 51270069822, 3 | "Unit tests (iPhone)" got no runner on the third attempt |
| `never-acquired-beside-time-limit` | UI Tests 50108022527, 1 | two shards got no runner, two hit their time limit |

- `run.json` is `actions/runs/<id>/attempts/<n>`, which has the shape of
  `actions/runs/<id>` (what the script reads) for that attempt.
- `jobs.json` is `actions/runs/<id>/attempts/<n>/jobs?per_page=100`.
- `annotations-<job id>.json` is `check-runs/<job id>/annotations`, for each
  job that neither succeeded nor was skipped.

The list of newer runs is not recorded; the suite writes it for each case.

To record another, from the repository root (`$1` directory, `$2` run, `$3` attempt):

```bash
R=repos/tylervick/waddle; d=Scripts/fixtures/rerun-unacquired-jobs/$1; mkdir -p "$d"
gh api "$R/actions/runs/$2/attempts/$3" | jq '{id,name,path,event,status,conclusion,run_attempt,run_number,workflow_id,head_branch,head_sha,created_at,updated_at,repository:{full_name:.repository.full_name},head_repository:{full_name:.head_repository.full_name}}' > "$d/run.json"
gh api "$R/actions/runs/$2/attempts/$3/jobs?per_page=100" | jq '{total_count,jobs:[.jobs[]|{id,run_id,run_attempt,name,status,conclusion,created_at,started_at,completed_at,labels,runner_id,runner_name,steps:[.steps[]|{name,status,conclusion,number}]}]}' > "$d/jobs.json"
jq -r '.jobs[]|select(.conclusion!="success" and .conclusion!="skipped")|.id' "$d/jobs.json" | while read -r j; do
  gh api "$R/check-runs/$j/annotations" | jq '[.[]|{path,start_line,end_line,annotation_level,title,message,raw_details}]' > "$d/annotations-$j.json"
done
```
