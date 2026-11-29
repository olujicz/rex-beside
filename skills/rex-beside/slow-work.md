# Slow work: recipes

Each recipe says which case it is, gives the `beside` command, and says what
"done" and "failed" look like. Names such as `api`, `prod` and `app` are
examples: use the real ones. Collect results with
`beside --wait LABEL --timeout DUR` as SKILL.md describes.

The two cases:

- **Slow command.** The command itself takes long and its exit status is
  the result. Run it with `beside --after 0` (known slow) or `--after 15s`
  (unsure).
- **Converges later.** The command returns quickly, but the change goes on
  after it. Run it as usual, then watch the end state with `--watch` (or a
  native waiter under `--after 0`).

A `--watch` round's stdout and stderr both go to the CHECK on stdin. Without
`--until`, a round that exits 0 ends the watch; with `--until`, the status
command's exit status is ignored, so a round that fails (say, the resource
doesn't exist yet) just waits for the next one. `--fail` is checked before
`--until`. `--timeout` also cuts off a round that hangs, but the watch then
ends; give network calls their own short limit (`kubectl
--request-timeout=10s`, as below) so one slow round only skips a beat.

## Infrastructure

### Terraform / OpenTofu

Slow command. Make a saved plan and show it to the user. Apply it only
after they approve it: applying a saved plan doesn't prompt (stdin is
`/dev/null`), so their approval of the plan is the only confirmation.

```sh
terraform plan -input=false -out=tfplan
# show the plan; wait for the user's approval
beside --after 0 -p below tf -- terraform apply -input=false tfplan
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
beside --after 0 -p below rollout -- kubectl rollout status deployment/api -n prod --timeout=10m
```

Done: exit 0, `successfully rolled out`. Failed: non-zero exit, such as
`exceeded its progress deadline` or the timeout. Use
`statefulset/NAME` or `daemonset/NAME` the same way.

### Kubernetes conditions (kubectl wait)

Converges later. `kubectl wait` prints nothing until it ends, so watch a
`kubectl get` table and use `kubectl wait --timeout=0` (check once) as the
CHECK. Here a migration Job:

```sh
beside -p below migrate-job --watch --every 5s --timeout 20m \
    --until 'kubectl wait --for=condition=Complete job/migrate -n prod --timeout=0' \
    --fail 'kubectl wait --for=condition=Failed job/migrate -n prod --timeout=0' \
    -- sh -c 'kubectl get job migrate -n prod --request-timeout=10s &&
        kubectl get pods -l job-name=migrate -n prod --request-timeout=10s'
```

Done: exit 0. Failed: exit 1 (the Job failed) or 124 (timed out). Another
condition: `--for=jsonpath='{.status.loadBalancer.ingress}' service/NAME`.
Don't use `--for=condition=Available` for a Deployment you changed: it stays
True through a rolling update, so it reports success at once. Use
`kubectl rollout status` (above); `Available` only fits a newly created
Deployment.

### Helm

Slow command. `helm upgrade --install --wait` returns when the release's
resources are ready, but prints little while it waits. Give the user the pods
too, in a pane you close when Helm ends:

```sh
beside --after 0 -p below helm -- helm upgrade --install api ./chart -n prod --wait --timeout 10m
beside -p below pods -- kubectl get pods -n prod -l app.kubernetes.io/instance=api --watch
```

Done: exit 0 and `STATUS: deployed`. Failed: non-zero exit (`timed out
waiting for the condition`, a failed hook). Add `--rollback-on-failure`
(Helm 4) or `--atomic` (Helm 3) only if the user wants an automatic rollback.

### Argo CD

Converges later. After a push to the GitOps repo, the Application syncs to
the new commit. Watch the Application through kubectl (no Argo CD login
needed) and require the pushed revision, since the old one was already
Synced and Healthy.

Columns: SYNC, HEALTH and REVISION describe the comparison with the
revision Argo CD last fetched, which moves to the new commit before any sync
starts. PHASE is the last sync operation's, and OP-REV and RESULT-REV the
revision that operation was for, so a failure from the previous sync doesn't
count:

```sh
rev=$(git rev-parse HEAD)
beside -p below argocd --watch --every 10s --timeout 20m \
    --until "awk -v r='$rev' 'NR > 1 && \$1 == \"Synced\" && \$2 == \"Healthy\" && \$4 == r { ok = 1 } END { exit !ok }'" \
    --fail "awk -v r='$rev' 'NR > 1 && ((\$3 ~ /^(Failed|Error)\$/ && (\$5 == r || \$6 == r)) || (\$1 == \"Synced\" && \$2 == \"Degraded\" && \$4 == r)) { bad = 1 } END { exit !bad }'" \
    -- kubectl get application api -n argocd --request-timeout=10s -o \
    custom-columns=SYNC:.status.sync.status,HEALTH:.status.health.status,PHASE:.status.operationState.phase,REVISION:.status.sync.revision,OP-REV:.status.operationState.operation.sync.revision,RESULT-REV:.status.operationState.syncResult.revision
```

Done: exit 0 (Synced and Healthy at the new revision). Failed: exit 1 (a
sync to the new revision failed, or the app is Synced to it but Degraded) or
124 (Argo CD may not have noticed the commit: `argocd app sync api` or a
refresh helps). Right after the sync, Argo CD can show Healthy for a moment
before it has assessed the new pods; to be sure, follow a converged watch
with the `kubectl rollout status` recipe for the app's Deployments. With
the Argo CD CLI logged in,
`beside --after 0 -p below argocd -- argocd app wait api --sync --health --timeout 600`
is a quieter alternative.

### Flux

Slow command. `flux reconcile` makes Flux fetch the source and apply now,
prints progress, and waits until it is done:

```sh
beside --after 0 -p below flux -- flux reconcile kustomization apps --with-source --timeout 10m
```

Done: exit 0 and `applied revision`. Failed: non-zero exit with the
Kustomization's error. Use `flux reconcile helmrelease NAME -n NS` for a
HelmRelease. Without `reconcile`, watch `flux get kustomizations` with
`--until "grep -q '$rev'"` (the full commit SHA) as for Argo CD.

### cert-manager

Converges later. After applying a Certificate, watch it with the requests,
orders and challenges that issue it:

```sh
beside -p below cert --watch --every 10s --timeout 15m \
    --until 'kubectl wait --for=condition=Ready certificate/api-tls -n prod --timeout=0' \
    -- kubectl get certificate,certificaterequest,order,challenge -n prod --request-timeout=10s
```

Done: exit 0. Failed: 124; `cmctl status certificate api-tls -n prod` or
`kubectl describe challenge -n prod` says why (often DNS or HTTP-01
reachability). A renewed certificate was already Ready: check its
`.status.notAfter` changed instead.

### AWS CloudFormation and CDK

Slow command. CDK prints stack events as it deploys. Show the user
`cdk diff` first and deploy only after they approve it, because
`--require-approval never` skips CDK's own confirmation:

```sh
npx cdk diff api-stack
# show the diff; wait for the user's approval
beside --after 0 -p below cdk -- npx cdk deploy api-stack --require-approval never --progress events
```

`aws cloudformation deploy` waits too, but prints only `Waiting for stack
create/update to complete`. Run it, and beside it a watcher on the stack's
status and latest events. The stack still shows its last `*_COMPLETE` until
the change set runs, so note `LastUpdatedTime` first and let the CHECKs
accept only a status with a newer one:

```sh
before=$(aws cloudformation describe-stacks --stack-name api --query 'Stacks[0].LastUpdatedTime' --output text 2>/dev/null)
beside --after 0 -p below cfn -- aws cloudformation deploy --stack-name api --template-file stack.yaml --no-fail-on-empty-changeset
beside -p below cfn-events --watch --every 10s --timeout 1h \
    --until "awk -v b='$before' 'NR == 1 && \$2 != b && \$1 ~ /^(CREATE|UPDATE|IMPORT)_COMPLETE\$/ { ok = 1 } END { exit !ok }'" \
    --fail "awk -v b='$before' 'NR == 1 && \$2 != b && \$1 ~ /FAILED\$|ROLLBACK_COMPLETE\$/ { bad = 1 } END { exit !bad }'" \
    -- sh -c 'aws cloudformation describe-stacks --stack-name api --query "Stacks[0].[StackStatus,LastUpdatedTime]" --output text &&
        aws cloudformation describe-stack-events --stack-name api --no-paginate --query "StackEvents[:15].[Timestamp,LogicalResourceId,ResourceStatus,ResourceStatusReason]" --output text'
```

Done: the `cfn` pane exits 0 and the watcher with it (`*_COMPLETE`).
Failed: non-zero exit and exit 1 (`*_FAILED`, or rolled back); the events
show the resource that failed. If `deploy` says there are no changes, close
the watcher: it would only time out.

### AWS ECS service

Converges later. `aws ecs update-service` returns at once; the new
deployment rolls out. Its `rolloutState` goes `IN_PROGRESS`, then
`COMPLETED` or `FAILED` (with the deployment circuit breaker):

```sh
beside -p below ecs --watch --every 10s --timeout 30m \
    --until "awk '\$1 == \"PRIMARY\" && \$2 == \"COMPLETED\" { ok = 1 } END { exit !ok }'" \
    --fail "awk '\$1 == \"PRIMARY\" && \$2 == \"FAILED\" { bad = 1 } END { exit !bad }'" \
    -- aws ecs describe-services --cluster prod --services api \
    --query 'services[0].deployments[].[status,rolloutState,runningCount,desiredCount,rolloutStateReason]' --output text
```

Done: exit 0. Failed: exit 1 (the reason is in the last column) or 124.
Services without `rolloutState` (blue/green, Classic Load Balancer): watch
until the PRIMARY deployment's running count equals its desired count and it
is the only deployment.

### AWS EKS node group

Converges later. `aws eks update-nodegroup-version` (or
`update-nodegroup-config`) prints an update ID. Keep it, then watch the
update and the nodes:

```sh
update_id=$(aws eks update-nodegroup-version --cluster-name prod --nodegroup-name workers \
    --query update.id --output text)
beside -p below nodegroup --watch --every 30s --timeout 1h \
    --until "head -1 | grep -qx Successful" \
    --fail "head -1 | grep -Eqx 'Failed|Cancelled'" \
    -- sh -c 'aws eks describe-update --name prod --nodegroup-name workers --update-id "$1" --query update.status --output text &&
        kubectl get nodes -L eks.amazonaws.com/nodegroup --request-timeout=10s' sh "$update_id"
```

Done: exit 0. Failed: exit 1; `aws eks describe-update` shows `errors`.

### AWS RDS

Converges later. After `aws rds modify-db-instance --apply-immediately`, the
status can still read `available` for a moment, so also require that no
changes are pending (needs `jq`):

```sh
beside -p below rds --watch --every 30s --timeout 1h \
    --until 'jq -e ".status == \"available\" and ((.pending // {}) | length == 0)"' \
    --fail 'jq -e ".status | test(\"failed|incompatible|storage-full\")"' \
    -- aws rds describe-db-instances --db-instance-identifier app-db \
    --query 'DBInstances[0].{status:DBInstanceStatus,pending:PendingModifiedValues}' --output json
```

Done: exit 0. Failed: exit 1 or 124.

### GCP

Slow command. Most `gcloud` commands that start a long operation wait for it
and print progress unless given `--async`. Run them without `--async`, with
`--quiet` so they don't prompt; `--quiet` accepts the prompt's default, so
run it only for a change the user has approved:

```sh
beside --after 0 -p below gke -- gcloud container clusters upgrade prod --location europe-west1 --quiet
beside --after 0 -p below run -- gcloud run deploy api --image "$image" --region europe-west1 --quiet
```

Done: exit 0. Failed: non-zero exit and `ERROR:`.

For a GKE operation started elsewhere (or with `--async`), set `op` to its ID
from
`gcloud container operations list --location europe-west1 --filter='status!=DONE'`
and watch that operation. An operation can end `DONE` with an error, so
"done" needs both:

```sh
beside -p below gke-op --watch --every 15s --timeout 1h \
    --until "awk '/^status: DONE\$/ { done = 1 } /^error:/ { err = 1 } END { exit !(done && !err) }'" \
    --fail "grep -q '^error:'" \
    -- gcloud container operations describe "$op" --location europe-west1
```

Done: exit 0. Failed: exit 1; the `error:` block says why.

### Azure

Converges later. Start the deployment with `--no-wait` under a new name, then
watch its state (first line) and its operations:

```sh
name=api-$(date +%Y%m%d%H%M%S)
az deployment group create -g prod -n "$name" -f main.bicep --no-wait
beside -p below azure --watch --every 15s --timeout 1h \
    --until "head -1 | grep -qx Succeeded" \
    --fail "head -1 | grep -Eqx 'Failed|Canceled'" \
    -- sh -c 'az deployment group show -g prod -n "$1" --query properties.provisioningState -o tsv &&
        az deployment operation group list -g prod -n "$1" --query "[].{resource:properties.targetResource.resourceName, state:properties.provisioningState}" -o table' sh "$name"
```

Done: exit 0. Failed: exit 1; the operations table shows which resource
failed.

### DNS propagation

Converges later. Ask a resolver until the record has the new value:

```sh
beside -p below dns --watch --every 30s --timeout 1h \
    --until "grep -qx '203.0.113.10'" \
    -- dig +short A api.example.com @1.1.1.1
```

Done: exit 0. Failed: 124; check the record at the zone's own name server
(`dig +short NS example.com`) to tell a wrong record from a slow cache.

### HTTP health endpoint

Converges later. Without `--until`, the first round where `curl -f` succeeds
ends the watch:

```sh
beside -p below health --watch --every 5s --timeout 10m -- curl -fsS https://api.example.com/healthz
```

To wait for the new version rather than any healthy one, check what it
returns: `--until 'grep -qF 1.4.2' -- curl -fsS https://api.example.com/version`.
Done: exit 0. Failed: 124; the pane shows the last response or error.

## Development

### Container image build

Slow command. Ask for plain progress so the pane shows each step:

```sh
beside --after 0 -p below image -- docker build --progress=plain -t api:dev .
beside --after 0 -p below image -- podman build -t api:dev .
```

Done: exit 0. Failed: non-zero exit; the failing step is near the end.

### Compiling a large project

Slow command if it builds from scratch, unsure for an incremental build:

```sh
beside --after 15s -p below build -- make -j8
beside --after 15s -p below build -- cargo build --release
```

Done: exit 0. Failed: non-zero exit; collect the output with `--wait` into a
file and read the first errors, not only the last lines.

### Long test suite

Slow command. A suite the user wants to watch that may outlast your shell
tool's limit:

```sh
beside --after 0 -p below tests -- npm test
beside --wait tests --timeout 90s >"${TMPDIR:-/tmp}/tests.out" 2>&1; echo "exit $?"
```

Done: exit 0. Failed: the test runner's non-zero exit. For a suite that
finishes within your limit, `beside -p below tests -w -- npm test` is
simpler.

### Dependency install

Unsure: a warm cache makes it quick.

```sh
beside --after 15s -p below deps -- npm ci
beside --after 15s -p below deps -- pnpm install --frozen-lockfile
beside --after 15s -p below deps -- uv sync --locked
```

Done: exit 0. Failed: non-zero exit; a lockfile mismatch is the usual cause.

### Database migration

Unsure: most migrations are quick, a data migration on a big table is not.
Never interrupt one.

```sh
beside --after 15s -p below migrate -- npx prisma migrate deploy
beside --after 15s -p below migrate -- alembic upgrade head
beside --after 15s -p below migrate -- bin/rails db:migrate
```

Done: exit 0, then confirm the schema version (`alembic current`,
`npx prisma migrate status`, `bin/rails db:version`). Failed: non-zero
exit; report the failing migration and leave the pane open.

### CI run

Converges later: the push returns at once. GitHub Actions: a push often
starts several workflows, so watch every run for the commit, one line each
(status, conclusion, workflow, run ID). Done means at least one run and every run
completed with `success` (or `skipped`/`neutral`); failed means any completed
run with another conclusion:

```sh
sha=$(git rev-parse HEAD)
beside -p below ci --watch --every 20s --timeout 1h \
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

GitLab: `glab ci status --wait` waits for the current branch's pipeline and
prints each job:

```sh
beside --after 0 -p below ci -- glab ci status --wait
```

Read the final status in its output rather than trusting the exit status.

### Dev server becoming ready

Converges later. Start the server in its own pane, then wait for it to
answer. Close the `ready` pane when it ends; the server pane stays:

```sh
beside -p below devserver -- npm run dev
beside -p below ready --watch --every 1s --timeout 90s -w -- curl -fsS -o /dev/null http://localhost:3000/
```

Done: exit 0. Failed: 124; the `devserver` pane shows why it didn't start.

## Anything else: a status command and a CHECK

For an in-house tool or anything not listed, find a command that prints the
current state, and decide which output means done and which means failed:

```sh
beside -p below LABEL --watch --every 10s --timeout 30m \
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
  `beside --after 15s -p below LABEL -- ./deploy.sh` is enough.
