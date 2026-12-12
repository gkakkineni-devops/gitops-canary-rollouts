# gitops-canary-rollouts

[![ci](https://github.com/gkakkineni-devops/gitops-canary-rollouts/actions/workflows/ci.yml/badge.svg)](https://github.com/gkakkineni-devops/gitops-canary-rollouts/actions/workflows/ci.yml)

A small Helm chart that releases a web service as a canary with Argo Rollouts, and an Argo CD Application that keeps a cluster in sync with this repo.

This is a practice project. It uses a public demo image (`argoproj/rollouts-demo`), not code from my job.

## What happens on a release

1. You change the image tag in `charts/demo-service/values.yaml` and push to `main`.
2. Argo CD sees the change and syncs it.
3. Argo Rollouts starts the new version beside the old one: 20% first, then 60%, then everything. It pauses between steps.
4. While it pauses, a small check job sends requests to the canary and expects a 200 each time. If the check fails, the release stops and the old version keeps serving.
5. If the new pods never become ready (a bad image tag, say), the release is aborted after `progressDeadlineSeconds` and users stay on the old version.

```mermaid
flowchart LR
    git[Push to main] --> argo[Argo CD syncs]
    argo --> rollout[Rollout: new pods start]
    rollout --> s20[20% canary]
    s20 --> check1{Check job: 200?}
    check1 -- yes --> s60[60% canary]
    s60 --> check2{Check job: 200?}
    check2 -- yes --> full[100% new version]
    check1 -- no --> abort[Abort, old version keeps serving]
    check2 -- no --> abort
```

The boxes are the steps in `charts/demo-service/values.yaml`. The check job is the AnalysisTemplate.

## Layout

```
charts/demo-service/    Helm chart: Rollout, two Services, AnalysisTemplate
argocd/application.yaml Argo CD Application (auto-sync, prune, self-heal)
scripts/e2e.sh          the release test that CI runs
.github/workflows/      CI
```

## Try it yourself

You need a cluster (kind works), Helm, and Argo Rollouts installed.

```
kubectl create namespace argo-rollouts
kubectl apply --server-side -n argo-rollouts -f https://github.com/argoproj/argo-rollouts/releases/latest/download/install.yaml
helm install demo charts/demo-service -n demo --create-namespace
kubectl argo rollouts get rollout demo -n demo --watch
```

Then release a new version: `helm upgrade demo charts/demo-service -n demo --set image.tag=yellow` and watch it step through.

To use Argo CD instead, install it and apply `argocd/application.yaml`.

## How it's tested

CI does two things on every push.

**Lint and validate.** `helm lint --strict`, render the chart, check the output against the Kubernetes and Argo schemas with kubeconform, and run a Trivy config scan.

**Release test on a real cluster.** CI starts a kind cluster, installs Argo Rollouts, then `scripts/e2e.sh`:

- installs the chart,
- ships a good release and checks it finishes healthy on the new version,
- ships a release with an image tag that doesn't exist and checks the rollout fails,
- checks the stable service still answers with a 200 and the pods are still on the last good version,
- ships a release whose pods start fine but whose check gets a 404, and checks that the AnalysisRun fails and the stable version doesn't change,
- turns on the Prometheus check and runs one release that should pass it and one that should be rolled back.

## Limits

- Traffic is split by replica count, not by a traffic router, so 20% is approximate. A real setup would use an ingress or service mesh for exact weights.
- By default the check only tests that the canary answers with a 200. There is an optional Prometheus check for error rate and p95 latency (below), but the demo app exports no metrics, so CI tests it with fixed numbers and the default queries have never run against real data.
- I haven't pointed this at a cloud cluster. CI runs it on kind.

## Checking real numbers (optional)

```bash
helm upgrade --install demo charts/demo-service -n demo \
  --set analysis.prometheus.enabled=true \
  --set analysis.prometheus.address=http://prometheus.monitoring.svc:9090
```

This adds two checks next to the 200 check: the canary's share of 5xx answers (at most 5%) and its p95 latency (at most 0.5s). The queries are in `values.yaml`. They expect `http_requests_total` and `http_request_duration_seconds` with a `service` label, so change them to match your app. An empty result fails the release, so a canary with no traffic is rolled back. Lengthen the pauses too, because the check ends when the steps do.

## If something doesn't work

- **The rollout sits at "Progressing" and never finishes.** Run `kubectl argo rollouts get rollout demo -n demo`. A bad image tag shows pods stuck in `ImagePullBackOff`. After `progressDeadlineSeconds` (90 seconds by default) the release is aborted and the old version keeps serving, so this is the chart doing its job. Fix the tag and release again.
- **The release stopped after the first step.** The check job probably failed. Look at the AnalysisRun with `kubectl get analysisrun -n demo` and read the check pod's log. It prints one line per request with the status code, and it fails on the first one that isn't a 200.
- **`kubectl argo rollouts` says the command isn't found.** It is a separate kubectl plugin, not part of kubectl. Install it from the Argo Rollouts releases page.
- **`kubectl apply` of the Argo Rollouts install file fails with an "annotation too long" error.** Newer install files are big. Use `kubectl apply --server-side`, which is what CI does.
- **Weights don't look exactly like 20% and 60%.** Expected. With no ingress or mesh, traffic follows replica counts, so with 5 replicas 20% is one pod. See Limits.

## What I'd do next

- Give the demo a service that exports metrics, so CI can run the real error rate and latency queries instead of fixed numbers.
- Put an ingress or a service mesh in front so the weights are exact instead of following replica counts.
- Run the Argo CD Application against a cluster in CI too, so the sync path gets tested and not only the Helm release.

## License

MIT
