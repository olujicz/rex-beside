# Slow work: recipes

Each recipe says which case it is, gives the `beside` command, and says what
"done" and "failed" look like. Names such as `api`, `prod` and `app` are
examples: use the real ones. Collect results with
`beside wait LABEL --timeout DUR` as SKILL.md describes.

The two cases:

- **Slow command.** The command itself takes long and its exit status is
  the result. Run it with `beside run LABEL -k` (known slow) or
  `beside run LABEL -w --timeout 15s` (unsure).
- **Converges later.** The command returns quickly, but the change goes on
  after it. Run it as usual, then watch the end state with `beside watch` (or a
  native waiter under `-k`).

A `beside watch` round's stdout and stderr both go to the CHECK on stdin. Without
`--until`, a round that exits 0 ends the watch; with `--until`, the status
command's exit status is ignored, so a round that fails (say, the resource
doesn't exist yet) just waits for the next one. `--fail` is checked before
`--until`. `--timeout` also cuts off a round that hangs, but the watch then
ends; give network calls their own short limit (`kubectl
--request-timeout=10s`, as below) so one slow round only skips a beat.

## Collect the result

Your shell tool has a time limit; don't block past it. For work that may
outlast it, start it with `-k` (or `-w --timeout DUR`) and collect the
result with `beside wait LABEL --timeout DUR`, with DUR below that limit
(`90s` under a 2-minute limit). Exit 75 means still running: do other work
or call it again. `beside wait` reads the pane, so it needs the pane open
(a pane already closed: exit 3, its result unknown); ask as often as you
like. A build's output can be long, so redirect it to
a file and read what you need. `beside watch` ends with 0 (done), 1
(`--fail` matched), 124 (timed out) or 130 (stopped in the pane).
`beside status` lists everything in flight.

The work runs in its own pane, so a command that asks for confirmation
waits there for the user.

## Recipes

### Terraform / OpenTofu

Slow command. Make a saved plan and show it to the user. Apply it only
after they approve it: applying a saved plan doesn't prompt, so their
approval of the plan is the only confirmation.

```sh
terraform plan -input=false -out=tfplan
# show the plan; wait for the user's approval
beside run tf -k -p below -- terraform apply -input=false tfplan
```

Done: exit 0 and `Apply complete!`. Failed: non-zero exit and `Error:` in
the output. Use `tofu` the same way. Never interrupt an apply: a
half-applied change is worse than a slow one.

### Kubernetes rollout (kubectl)

Converges later. `kubectl apply` returns once the API server has the
objects; the rollout goes on. `kubectl rollout status` prints progress
("2 of 3 updated replicas are available") and exits when it is done:

```sh
kubectl apply -f deploy.yaml
beside run rollout -k -p below -- kubectl rollout status deployment/api -n prod --timeout=10m
```

Done: exit 0, `successfully rolled out`. Failed: non-zero exit, such as
`exceeded its progress deadline` or the timeout. Use
`statefulset/NAME` or `daemonset/NAME` the same way.

### Long test suite

Slow command. A suite the user wants to watch that may outlast your shell
tool's limit:

```sh
beside run tests -k -p below -- npm test
beside wait tests --timeout 90s >"${TMPDIR:-/tmp}/tests.out" 2>&1; echo "exit $?"
```

Done: exit 0. Failed: the test runner's non-zero exit. For a suite that
finishes within your limit, `beside run tests -p below -w -- npm test` is
simpler.

### CI run

Converges later: the push returns at once. GitHub Actions: a push often
starts several workflows, so watch every run for the commit, one line each
(status, conclusion, workflow, run ID). Done means at least one run and every run
completed with `success` (or `skipped`/`neutral`); failed means any completed
run with another conclusion:

```sh
sha=$(git rev-parse HEAD)
beside watch ci -p below --every 20s --timeout 1h \
    --until "awk '{ n++ } \$1 != \"completed\" || \$2 !~ /^(success|skipped|neutral)\$/ { bad = 1 } END { exit !(n && !bad) }'" \
    --fail "awk '\$1 == \"completed\" && \$2 !~ /^(success|skipped|neutral)\$/ { bad = 1 } END { exit !bad }'" \
    -- gh run list --commit "$sha" --json status,conclusion,workflowName,databaseId \
    --jq '.[] | "\(.status) \(.conclusion) \(.workflowName) \(.databaseId)"'
```

Runs take a few seconds to appear after the push. Before you start the
watch, run the `gh run list` command until the workflows you expect are
listed; if you know how many there are, make the `--until` require them
(`n >= 3` instead of `n`). Done: exit 0. Failed: exit 1;
`gh run view RUN-ID --log-failed` (the last column) shows why.

GitLab: watch the pipeline of the current branch as a progress bar, jobs
done out of all jobs. Done: exit 0. Failed: exit 1;
`glab ci trace JOB` shows why:

```sh
beside watch ci --bar --every 15s --timeout 1h \
    --progress "grep '^jobs'" --until "grep -q '^pipeline success'" \
    --fail "grep -Eq '^pipeline (failed|canceled)'" \
    -- glab ci get -F json --jq '"pipeline \(.status)", "jobs \([.jobs[] | select(.status == "success" or .status == "skipped")] | length)/\(.jobs | length)", (.jobs[] | select(.status != "success") | "\(.status) \(.name)")'
```

The last line in the pane is the last job not yet passed. Without
`--bar`, `beside run ci -k -p below -- glab ci status --live` shows the job
list; read the final status in its output rather than trusting the exit
status.

### Argo CD sync as a progress bar

Converges later. Resources synced and healthy out of all, from the app's
JSON; put the status command in a script, as the quoting gets deep:

```sh
cat >/tmp/argo-status.sh <<'SH'
argocd app get "$1" --refresh -o json | jq -r '
  "app \(.status.sync.status) \(.status.health.status)",
  "resources \([.status.resources[] | select(.status == "Synced" and ((.health.status // "Healthy") == "Healthy"))] | length)/\(.status.resources | length)",
  (.status.resources[] | select(.status != "Synced" or ((.health.status // "Healthy") != "Healthy")) | "\(.kind)/\(.name) \(.status) \(.health.status // "")")'
SH
beside watch sync --bar --every 10s --timeout 20m \
    --progress "grep '^resources'" --until "grep -q '^app Synced Healthy'" \
    --fail "grep -q '^app .* Degraded'" -- sh /tmp/argo-status.sh APP
```

### Dev server becoming ready

Converges later. Start the server in its own pane, then wait for it to
answer. Close the `ready` pane when it ends; the server pane stays:

```sh
beside run devserver -p below -- npm run dev
beside watch ready -p below --every 1s --timeout 90s -w -- curl -fsS -o /dev/null http://localhost:3000/
```

Done: exit 0. Failed: 124; the `devserver` pane shows why it didn't start.

## Make the pane readable

The user watches the pane, so its output should answer "how far along, and
is anything wrong?" at a glance. Prefer a tool that already shows that over
raw `kubectl get` columns; check it is installed (`command -v`) and fall
back to the next one:

| Watching                         | Status command                                                                           |
| -------------------------------- | ---------------------------------------------------------------------------------------- |
| Argo CD sync                     | `argocd app get APP --refresh` (resource tree, sync and health each)                     |
| Argo Rollouts                    | `beside run rollout -k -- kubectl argo rollouts get rollout NAME -w`                     |
| Deployment or StatefulSet        | `kubectl status sts/NAME -n NS` (krew `status`), else `kubectl rollout status` with `-k` |
| Which pods are on which revision | `kubectl tree sts/NAME -n NS` (krew `tree`)                                              |
| Anything else, by hand           | `beside run LABEL -- hwatch -n 5 CMD`: highlights what changed between runs              |

When you write the status command yourself:

- Print a one-line verdict first (rolling 3/7 updated, 6/7 ready), then the
  details.
- Show what changes as the work goes on: the revision or version of each
  item (old/new), counts out of the total, the item that is not ready.
- Drop what never changes or is too long: shared name prefixes, domain
  suffixes, columns that are the same on every line.
- Put it in a script file when it gets longer than one pipe.

The header shows when the output last changed (`changed 6m ago`). If it
stops changing for longer than a round or two should take, look for a stall.

When the work has a count (jobs, resources, replicas, batches), print it as
`N/M` on its own line and pass `--progress "grep '^PREFIX'"`; with `--bar`
the pane is a small progress bar below the user's pane (bar, times, last
line, then the closing line), with the whole output when it fails. It
fits any work with a count: replicas ready, resources synced, rows or
files copied, batches migrated, regions deployed.

## Anything else: a status command and a CHECK

For an in-house tool or anything not listed, find a command that prints the
current state, and decide which output means done and which means failed:

```sh
beside watch LABEL -p below --every 10s --timeout 30m \
    --until "grep -q 'state: done'" \
    --fail "grep -Eq 'state: (failed|error)'" \
    -- ./tools/status.sh --env prod
```

- Make the status command print progress (counts, steps, events), so the
  pane shows how far along it is.
- Make `--until` match only the new state, such as the new version or
  revision, not a "done" left over from the last change.
- Give `--fail` for every failure state you know; otherwise a failure only
  shows up as a timeout.
- For a slow script that waits for itself and exits with the result,
  `beside run LABEL -w --timeout 15s -p below -- ./deploy.sh` is enough.
- Prefer a tool's own waiter when it prints progress: `kubectl rollout
status`, `helm upgrade --wait`, `flux reconcile`, `gcloud` without
  `--async`, `cdk deploy --progress events`. Watch a silent one (`kubectl
wait`, `aws … wait`) with a status command instead.
- A status that was already "done" before the change (an Argo CD app
  Synced and Healthy, a stack `UPDATE_COMPLETE`, a Ready certificate,
  `condition=Available` on a Deployment) proves nothing: require the new
  commit, version or timestamp in the CHECK.
- Flags that skip a confirmation (`--require-approval never`, `--quiet`,
  `-auto-approve`) are for changes the user has approved after seeing the
  plan or diff.
- Never interrupt an apply, a migration or a cluster upgrade halfway.
