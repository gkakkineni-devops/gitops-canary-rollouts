#!/usr/bin/env bash
# Runs against a real cluster (kind in CI). Needs helm, kubectl and the kubectl-argo-rollouts plugin.
set -euo pipefail

NS=demo
REL=demo
CHART=charts/demo-service

status() { kubectl argo rollouts status "$REL" -n "$NS" --timeout "${1:-240s}"; }
# Prints how many pods run each image, so the steps below can grep for the tag they expect.
stable_image() { kubectl get pods -n "$NS" -l app.kubernetes.io/name="$REL" -o jsonpath='{range .items[*]}{.spec.containers[0].image}{"\n"}{end}' | sort | uniq -c; }

# Waits up to 3 minutes for any AnalysisRun in the namespace to fail.
wait_for_failed_check() {
  for _ in $(seq 1 60); do
    if kubectl get analysisrun -n "$NS" -o jsonpath='{range .items[*]}{.status.phase}{"\n"}{end}' | grep -qx Failed; then
      return 0
    fi
    sleep 3
  done
  return 1
}
# Prints the phase of one metric from the AnalysisRuns, for example Successful or Failed.
metric_phase() { kubectl get analysisrun -n "$NS" -o jsonpath="{.items[*].status.metricResults[?(@.name=='$1')].phase}"; }

echo "== 1. first install (blue)"
helm upgrade --install "$REL" "$CHART" -n "$NS" --create-namespace --set replicaCount=3
status

echo "== 2. good release (yellow) should roll out in steps and finish healthy"
helm upgrade "$REL" "$CHART" -n "$NS" --set replicaCount=3 --set image.tag=yellow
status 300s
stable_image | tee /tmp/images.txt
grep -q 'rollouts-demo:yellow' /tmp/images.txt

echo "== 3. bad release (image tag that does not exist) should be aborted"
helm upgrade "$REL" "$CHART" -n "$NS" --set replicaCount=3 --set image.tag=does-not-exist --set progressDeadlineSeconds=60
if status 200s; then
  echo "expected the bad release to fail, but it went healthy" >&2
  exit 1
fi
kubectl argo rollouts get rollout "$REL" -n "$NS" || true

echo "== 4. users should still be served by the last good version"
kubectl run probe -n "$NS" --rm -i --restart=Never --image=curlimages/curl:8.23.0 -- \
  curl -sf -o /dev/null -w 'stable service answered with %{http_code}\n' "http://$REL-stable.$NS.svc/"
stable_image | tee /tmp/images2.txt
grep -q 'rollouts-demo:yellow' /tmp/images2.txt

echo "== 5. pods that start fine but fail the check (green) should be rolled back"
# The path only exists for the check, so the pods pass their readiness probe and the check gets a 404.
stable_before=$(kubectl get rollout "$REL" -n "$NS" -o jsonpath='{.status.stableRS}')
kubectl delete analysisrun -n "$NS" --all
helm upgrade "$REL" "$CHART" -n "$NS" --set replicaCount=3 --set image.tag=green --set analysis.path=/no-such-page
if ! wait_for_failed_check; then
  echo "expected the check to fail, but no AnalysisRun failed" >&2
  exit 1
fi
kubectl get analysisrun -n "$NS"
if status 120s; then
  echo "expected the release to be aborted, but it went healthy" >&2
  exit 1
fi
stable_after=$(kubectl get rollout "$REL" -n "$NS" -o jsonpath='{.status.stableRS}')
if [ "$stable_after" != "$stable_before" ]; then
  echo "the stable version changed from $stable_before to $stable_after" >&2
  exit 1
fi

echo "== 6. the optional Prometheus gate passes a good release"
# The demo app has no metrics, so the queries here are fixed numbers. That tests the wiring and the
# thresholds against a real Prometheus, not the default queries.
kubectl create deployment prom -n "$NS" --image=prom/prometheus:v3.13.5 --port=9090
kubectl expose deployment prom -n "$NS" --port=9090
kubectl rollout status deployment/prom -n "$NS" --timeout=120s
kubectl run prom-probe -n "$NS" --rm -i --restart=Never --image=curlimages/curl:8.23.0 -- \
  curl -sf --retry 15 --retry-delay 2 --retry-connrefused "http://prom.$NS.svc:9090/-/ready"
prom=(--set analysis.prometheus.enabled=true --set analysis.prometheus.address="http://prom.$NS.svc:9090"
  --set analysis.prometheus.initialDelay=0s --set analysis.prometheus.latencyQuery='vector(0.1)')
kubectl delete analysisrun -n "$NS" --all
helm upgrade "$REL" "$CHART" -n "$NS" --set replicaCount=3 --set image.tag=red \
  "${prom[@]}" --set analysis.prometheus.errorRateQuery='vector(0.01)'
status 300s
kubectl get analysisrun -n "$NS"
metric_phase error-rate | grep -q Successful
metric_phase p95-latency | grep -q Successful

echo "== 7. and rolls back one whose error rate is too high"
stable_before=$(kubectl get rollout "$REL" -n "$NS" -o jsonpath='{.status.stableRS}')
kubectl delete analysisrun -n "$NS" --all
helm upgrade "$REL" "$CHART" -n "$NS" --set replicaCount=3 --set image.tag=orange \
  "${prom[@]}" --set analysis.prometheus.errorRateQuery='vector(0.5)'
if ! wait_for_failed_check; then
  echo "expected the error rate check to fail, but no AnalysisRun failed" >&2
  exit 1
fi
metric_phase error-rate | grep -q Failed
if status 120s; then
  echo "expected the release to be aborted, but it went healthy" >&2
  exit 1
fi
stable_after=$(kubectl get rollout "$REL" -n "$NS" -o jsonpath='{.status.stableRS}')
if [ "$stable_after" != "$stable_before" ]; then
  echo "the stable version changed from $stable_before to $stable_after" >&2
  exit 1
fi

echo "all checks passed"
