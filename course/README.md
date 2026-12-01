# 🏁 Ship It: a CI/CD Factory on Kubernetes

> **The goal:** *Create CI/CD pipelines using Jenkins and GitHub Actions or GitLab CI with automated build and deployment stages.*
>
> ⏱ 2–3 hours · 🟡→🔴 · Needs: your course cluster (kind / Docker Desktop / minikube / Killercoda), `kubectl`, `helm`, about 3 GB of free memory, and [K05](../../../kubernetes/05-services/README.md) to [K16](../../../kubernetes/16-pod-security/README.md) under your belt. No cluster? Use the [Docker Compose edition](../../compose-edition/README.md).
>
> **After every phase run `./cicd-observability/projects/ship-it/scripts/verify.sh N`**: it asks the cluster and prints ✔ or ✖ with a hint.

> 🧭 **Before you begin (30 seconds, same for every project)**
> 1. Open a terminal **in the course folder** (the one that contains `cicd-observability/` and `cloud-native-ops/`). Check with `ls`. Every command below is written to run from there, so you never need `cd`.
> 2. `kubectl get nodes` must show every node **Ready**. If it errors, fix your cluster first (kind, minikube, Docker Desktop, Killercoda or iximuz all work).
> 3. Run **one project at a time**. Finished? Run its `cleanup.sh` before starting another.
> 4. Every step ends with a ✔ or ✖ line. If you see a ✖, read the `→` hint under it. Still stuck? Copy that line and what is printed after it, and ask.
> 5. In a browser lab (Killercoda, iximuz) pages like Grafana open through the lab's **port / Traffic** panel, not `localhost`; each step says which port.
> 6. 📝 **This is a demo, not production.** On a small lab (under about 2.6 GB free) the scripts print a *DEMO MODE* / *SMALL LAB* notice and switch to **smaller demo sizes** by themselves (for example Jenkins with a 512 MB Java heap, Prometheus keeping 2 hours of data); force the normal sizes with `SMALL_LAB=0`. A real cluster would give each of these tools more room (for example Jenkins about 2 GB, Prometheus several GB) and would run them on separate nodes. If a Pod stays Pending or keeps restarting, memory is the reason: free some or use a bigger cluster.
> 7. 💻 **Best way to learn: your own computer.** [Run every project on a local kind cluster](../../local-cluster/README.md) that stays up until you stop it (`local-cluster.sh check` tells you if your machine is ready).

## 🎯 The mission
The Chai Stall is deployed by an engineer typing `kubectl apply`. It broke production twice last month. **Build the factory that ships it, inside your cluster**: a commit is tested, scanned, built into an image, published, deployed to staging, approved by a human, and released to production with a strategy that **rolls itself back**. Then prove that every gate stops a different kind of bad change.

```mermaid
flowchart LR
  DEV[👩‍💻 git push] --> GT[(Gitea<br/>namespace cicd)]
  GT -->|webhook| JK
  subgraph JK [Jenkins · namespace cicd · one build Pod per run]
    T[🧪 test] --> C[⚡ secret scan ‖ chart + API-server check] --> B[📦 Kaniko build] --> S[🔍 Trivy] --> PU
  end
  PU[(registry<br/>:5000 / NodePort 30500)] --> ST[🧱 stall-staging<br/>helm release chai-stall]
  ST --> AP{🙋 approval}
  AP --> RT{{🚦 Gateway + HTTPRoute<br/>weights}}
  RT -->|"100/0 · 0/100 · 80/20"| BL[chai-blue]
  RT --> GR[chai-green]
  GR -.canary check fails.-> RB[↩ weights back, build red]
```

## 🧩 Every piece is something you already know
| In this project | You met it in | Where it shows |
|---|---|---|
| a build agent that is a **Pod**, deleted afterwards | K02, K20 | `kubectl -n cicd get pods -w` while a build runs |
| the pipeline may deploy to two namespaces and **nowhere else** | K14 RBAC | `kubectl auth can-i … --as=system:serviceaccount:cicd:jenkins-agent` |
| registry and Git server with **volumes** | K10 PVCs | `kubectl -n cicd get pvc` |
| the app's **probes, limits, PDB, securityContext** | K08, K09, K17, K16 | [`chart/chai-stall`](../../k8s/chart/chai-stall/templates/deployment.yaml) |
| namespaces **enforce `restricted`** | K16 Pod Security | a root Pod is refused by the API server |
| **rolling update**, **Recreate** | K06 | `strategy:` in the chart |
| **blue/green** and **canary** by traffic **weights** | K05, K12 | `kubectl -n stall-prod get httproute chai -o yaml` |
| a release that fails **prints why, then rolls back** (`helm rollback`, weights) | K06 `rollout undo` | `helm history` |
| secrets as env from a **Secret** | K07 | `jenkins-lab-secrets` |
| a failing pipeline step ≈ a scenario you solved | S1–S6 | the [scenario map](#-when-the-pipeline-fails-it-is-a-scenario-you-have-solved) at the end |

## 📋 The phases

| # | Phase | You prove | Time |
|---|---|---|---|
| 0 | Pre-flight | the cluster and tools are ready | 5 m |
| 1 | **Install the platform** | registry, Git server, Jenkins, Gateway run in your cluster | 15 m |
| 2 | **Your repo → Git server → Jenkins** | a push reaches Jenkins; jobs are generated from Git | 10 m |
| 3 | **The first green pipeline** | test → build → scan → push → staging → production | 25 m |
| 4 | **Ship a feature, test-first** | a `git push` reaches production by itself | 25 m |
| 5 | **Release four ways and watch** | recreate, rolling, blue/green, canary, and the same bug through three of them | 45 m |
| 6 | **Break it on purpose** | seven gates, seven different failures | 30 m |
| 7 | Extend the factory | your own check, button, stage | 20 m |
| 8 | The same pipeline on GitHub Actions / GitLab CI | a second CI runs it | 30 m |
| 9 | Clean up | | 5 m |

---

## Phase 0: Pre-flight (5 min)
**First time on this machine?** Get the course (if the folder already exists, git says so and you can ignore that) and go into it. Do NOT use `--depth`: Jenkins needs the full history.
```bash
git clone https://github.com/vellankikoti/docker-k8s-zero-to-hero.git
cd docker-k8s-zero-to-hero
git pull
```
Then check your machine:
```bash
./cicd-observability/scripts/doctor.sh --k8s
kubectl config current-context        # must be your THROWAWAY course cluster (kind-… / docker-desktop / minikube)
kubectl get nodes                     # all Ready
```
Fix every ✖. A classic: the context points at a cluster that is not yours. (No default StorageClass is only a note: `k8s-up.sh` then falls back to plain Pod storage for the registry and Git server, see the troubleshooting table.)

> 💡 Cluster too small? The platform needs about 3 GB. Docker Desktop: Settings → Resources → 6 GB+. No Gateway controller yet? Phase 1 installs one (the K12 one).

## Phase 1: Install the platform (15 min)
```bash
./cicd-observability/scripts/k8s-up.sh
./cicd-observability/projects/ship-it/scripts/verify.sh 1
```
It takes 5 to 10 minutes (images, Jenkins plugins). While you wait, read what it installs: [`k8s/platform/`](../../k8s/platform/):

| File | What it creates | Lab |
|---|---|---|
| `00-namespaces.yaml` | `cicd`, `stall-staging`, `stall-prod`; the last two **enforce Pod Security `restricted`** | K16 |
| `rbac.yaml` | ServiceAccount `jenkins-agent` and a Role in each stall namespace | K14 |
| `registry.yaml` | the image registry (PVC + two Services: cluster DNS and NodePort 30500) | K05, K10 |
| `gitea.yaml` | a Git server for *your* app repo | K04 |
| `jenkins-values.yaml` | Jenkins by Helm: **configured as code**, secrets from a Secret | K19, K20 |
| `prod-gateway.yaml`, `prod-route.yaml` | production's `Gateway`, and its `HTTPRoute` signboard (created once; a re-run never touches the weights) | K12 |

### Look around (10 min): the cluster tells you everything
```bash
kubectl get pods -A | grep -vE 'kube-system|Running|Completed'     # nothing listed = all healthy
kubectl -n cicd get pods,svc,pvc
kubectl get ns --show-labels | grep -E 'cicd|stall'                # see the pod-security labels
```
Now two things you already know, in a new setting:
```bash
# 1. least privilege (K14): what may the PIPELINE'S ServiceAccount do?
kubectl auth can-i create deployments -n stall-prod  --as=system:serviceaccount:cicd:jenkins-agent    # yes
kubectl auth can-i create deployments -n kube-system --as=system:serviceaccount:cicd:jenkins-agent    # no

# 2. Pod Security (K16): the production namespace refuses a normal Pod
kubectl run rootpod --image=nginx -n stall-prod --dry-run=server
```
Read the refusal: *violates PodSecurity "restricted:latest"*. **Every image the pipeline ships must satisfy this**, or production will refuse it. That rule is your first, free, always-on security gate.

> 🔤 **One registry, two names.** Build Pods push to `registry.cicd.svc.cluster.local:5000` (cluster DNS). The node's kubelet cannot resolve cluster DNS, so it pulls from `localhost:30500` (the NodePort). Same bytes, same digest, two addresses. When an image "can't be pulled", ask first *who is pulling, and from where?* (Scenario S1.2.)

## Phase 2: Your repo → Git server → Jenkins (10 min)
Open the doors into the cluster, then create **your own** copy of the app:
```bash
./cicd-observability/scripts/forward.sh start
./cicd-observability/scripts/new-app-repo.sh
./cicd-observability/projects/ship-it/scripts/verify.sh 2
```
| Door | URL | Login |
|---|---|---|
| Jenkins | http://localhost:8081 | `admin` / `z2h-jenkins` |
| Git server | http://localhost:3001 | `z2h` / `z2h-gitea-pass` |
| Inbox | http://localhost:8025 | none |
| Staging | http://localhost:8082 | none |
| Production | http://localhost:8090 | none |

### 🧭 Who owns what (so nothing ever needs copying)
| | **The platform** (installed by `k8s-up.sh`) | **Your repo** (`~/chai-stall`) |
|---|---|---|
| What | the **logic of every pipeline stage** ([`k8s/pipeline/`](../../k8s/pipeline/): `stage.sh`, `k8s-deploy.sh`, `diagnose.sh`, …), the Jenkins and cluster setup | your **code** (`app/`), your **chart** (`chart/`), and the **shape** of your pipeline (`Jenkinsfile`: which stages, in which container, when) |
| Where it lives | a ConfigMap `z2h-pipeline`, mounted at `/opt/z2h` in every build Pod | your Git repository |
| Who changes it | the course, for everyone | you |
| To get a fix | `git pull` in the course repo, then **`./cicd-observability/scripts/k8s-up.sh`** (the one command you already know) | nothing: it is yours |

So a bug fix in how a stage works reaches everyone with one command and **no file is ever copied into your repo**. The same split exists in companies: a platform team owns the shared pipeline logic, product teams own their code and a small pipeline definition.

### 🌐 Using Killercoda or iximuz Labs (a browser lab)?
In a browser lab the cluster and your terminal live in a remote VM, so `http://localhost:8081` in *your* browser is **not** that VM. Two things make it work:

1. **`forward.sh start` detects the lab** (user `laborant`, a machine called `controlplane`, or Killercoda/iximuz markers) and listens on **all interfaces** instead of only `127.0.0.1`, because the lab's "open a port" feature reaches the VM from outside and cannot see a loopback-only listener. (Force it with `forward.sh start --lab`; force local-only with `--local`.)
2. **Expose each port with your lab's port feature** and open the link it gives you:

| Door | Port to expose | Killercoda |
|---|---|---|
| Jenkins | `8081` | menu → **Traffic / Ports** → enter `8081` |
| Git server | `3001` | same, `3001` |
| Inbox | `8025` | same, `8025` |
| Staging | `8082` | same, `8082` (after the first pipeline run) |
| Production | `8090` | same, `8090` |

In **iximuz Labs** use the lab's own port-exposing panel with the same port numbers. Inside the lab terminal nothing changes: `curl`, `git push` and `kubectl` keep using `http://localhost:PORT`.

> Jenkins and Gitea were tested behind a proxy that changes the client address (current Jenkins no longer ties its CSRF token to the client address, so *Build Now* works behind a lab proxy without any special setting). A yellow "reverse proxy set up is broken" notice in Jenkins' bell menu can appear in a lab; it is cosmetic and can be dismissed. If a page loads but a button fails, tell us which one.

> 🔁 **Did you do Ship It before, so `~/chai-stall` already exists?** `new-app-repo.sh` then stops with `✖ ... already exists` and your old copy keeps its **old `Jenkinsfile`** (the first run ends red; a newer one ends green). The pipeline *logic* needs no action: `./cicd-observability/scripts/k8s-up.sh` refreshes it for everyone. Only the `Jenkinsfile` is yours. To get the new one **without losing your other work**, paste these three lines (they replace any change you made to the Jenkinsfile yourself):
> ```bash
> cp ./cicd-observability/projects/ship-it/app-repo/Jenkinsfile ~/chai-stall/Jenkinsfile
> ```
> ```bash
> git -C ~/chai-stall commit -am "Jenkinsfile: the course's newest"
> ```
> ```bash
> git -C ~/chai-stall push
> ```
> Or start completely fresh: `./cicd-observability/projects/ship-it/scripts/cleanup.sh -y`, then Phase 1 again.

> 📌 **Your app repo is not the course repo.** `new-app-repo.sh` made `~/chai-stall` and pushed it to the Git server *inside your cluster*. You commit and push **there**. No GitHub account, no tokens, and **nothing you do can touch the shared course repository.** (This also removes the old "which branch is Jenkins building?" confusion: Jenkins always builds `main` of `chai-stall`.)

```bash
git -C ~/chai-stall log --oneline
```
✔ One line: `... Initial commit: the Chai Stall`.
```bash
git -C ~/chai-stall remote -v
```
✔ `origin  http://localhost:3001/z2h/chai-stall.git` (an ordinary Git repository).
```bash
ls ~/chai-stall
```
✔ `Jenkinsfile  Jenkinsfile.dynamic  README.md  app  chart  ci  jenkins  pipeline-config.json`
In **Gitea** (http://localhost:3001/z2h/chai-stall) look at *Settings → Webhooks*: one webhook points at Jenkins. In **Jenkins** open the **chai-stall** folder: `ci-cd`, `dynamic-checks`, `secrets-demo` and the `ops-*` buttons. Nobody clicked "New Item": the seed job read [`jenkins/jobs/*.groovy`](app-repo/jenkins/jobs/pipelines.groovy) from your repo and created them (Lab C03).

## Phase 3: The first green pipeline (25 min)
In a second terminal, watch the cluster work:
```bash
kubectl -n cicd get pods -w
```
In Jenkins open **chai-stall → ci-cd → Build Now**. This first build is only a **short hello**: Jenkins learns the pipeline's parameters. ✔ It ends **green in under a minute** and the console says `👋 First run: the parameters are now registered. Nothing was built or changed.` ✖ Red? → open the console and read the first red stage. Now the left menu says **Build with Parameters**: click it, leave every field as it is (`STRATEGY=bluegreen`, `REQUIRE_APPROVAL` ticked) and click **Build**. That is the real first pipeline.

**Watch the Pod appear.** A Pod named after the build starts with **five containers** (`jnlp` plus the four from [`ci/pod.yaml`](app-repo/ci/pod.yaml): `python`, `tools`, `kaniko`, `trivy`) and disappears when the build ends. Open one while it runs:
```bash
kubectl -n cicd describe pod -l jenkins=slave | grep -E 'Image:|Service Account|Containers:' 
```
The pipeline's stages, in [`Jenkinsfile`](app-repo/Jenkinsfile) (each stage's logic is in the platform's [`stage.sh`](../../k8s/pipeline/stage.sh): open it, it is short):

`Checkout → Test → [Secret scan ‖ Chart: lint + ask the API server] → Build image (Kaniko) → Scan image (Trivy) → Record the artifact → Deploy to staging → Approval → Release to production`

Things to notice:
- **Chart: lint + ask the API server** renders the Helm chart and sends it to the real API server with `--dry-run=server`: *the cluster itself* validates it (including Pod Security) **before** anything is built.
- **Kaniko** builds the image *without* a Docker daemon or the Docker socket, then pushes it to the registry. (The Compose edition mounted the Docker socket, which is root on the host; here, no.)
- **Deploy to staging** is `helm upgrade --install --wait`, then `helm test`. If the release is not healthy within 3 minutes, the build log first prints **the evidence** (Helm's message, the Deployment and Pods, the events, why each Pod is unhappy, what the containers printed: [`diagnose.sh`](../../k8s/pipeline/diagnose.sh)) and **only then rolls back**. (A plain `--atomic` rolls back first and deletes the very Pods you would need to look at.)
- At **Approval** the pipeline stops and waits for you. Press **Ship it**.

> ℹ️ **The scan stage and the network.** The scanner downloads its vulnerability database (from `mirror.gcr.io`, then `public.ecr.aws`, then `ghcr.io`: each is tried, twice) once per build. The default is `SCAN_MODE=report`: findings are shown and **nothing blocks**, even if no mirror is reachable (the log then says plainly that the image was *not* scanned). That is what lets the pipeline run on any cluster.
>
> To see the gate bite, run **Build with Parameters** with `SCAN_MODE=enforce`: a CRITICAL finding fails the build, and so does a scanner that cannot get its database (a gate that cannot check must not wave things through). If that fails with "no vulnerability database is reachable", your cluster has no route to those mirrors: use `report`. `skip` does not scan at all (labs only, never real life).

When it is green, check it, one command at a time. ✔ = what you should see.
```bash
./cicd-observability/projects/ship-it/scripts/verify.sh 3
```
✔ `All checks for '3' passed.` (the registry lists your image versions, for example `1.0.1`, `1.0.2`)
```bash
./cicd-observability/projects/ship-it/scripts/verify.sh 4
```
✔ `staging runs localhost:30500/chai-stall:1.0.N`, `production runs: chai-blue=...:1.0.N` and `ready replicas in production: 3`. (`N` is your build number.)
Staging did not exist when you opened the doors, so open them once more. It is safe to repeat:
```bash
./cicd-observability/scripts/forward.sh start
```
✔ Five doors, now including `staging  http://localhost:8082`.
```bash
curl -s localhost:8082/api/info
```
✔ `{"service": "chai-stall", "version": "1.0.N", "hostname": "chai-stall-...` (staging). ✖ Nothing printed? → you skipped the `forward.sh start` above.
```bash
curl -s localhost:8090/api/info
```
✔ The same, with `"hostname": "chai-blue-..."` (production, through the Gateway; the first release always goes to blue).
```bash
kubectl get deploy,pods,svc -n stall-staging
```
```bash
kubectl get deploy,pods,svc,httproute -n stall-prod
```
```bash
helm list -A
```
Open the build page: **Build Artifacts → `build-info.json`** holds the version, the image, its **digest** and the commit. That one file answers "what exactly runs in production, and where did it come from?" (Lab C04). Run it again with **Build with Parameters** and `REQUIRE_APPROVAL` unticked: no stop at all. That is continuous *deployment*; the first run was continuous *delivery*.

## Phase 4: Ship a feature, test-first (25 min)
The festival is coming: add **vada** (₹8). In **your** repo, the way a real team does: failing test first, then the code.

> 📍 **Where the files are:** in **your** repo, `~/chai-stall` (made by `new-app-repo.sh` in Phase 2), **not** in the course folder. Every command below uses that full path, so you can paste it from any folder. Check: `ls ~/chai-stall/app/app.py` (if it says *No such file*, run `./cicd-observability/scripts/new-app-repo.sh` from the course folder first).

**4a. 🔴 Red: push only the test.** Create the test file:
```bash
cat > ~/chai-stall/app/tests/test_menu.py <<'EOF'
"""The menu has vada (a new item for the festival season)."""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import app  # noqa: E402


class MenuTests(unittest.TestCase):
    def test_vada_is_on_the_menu_for_8_rupees(self):
        self.assertEqual(app.MENU.get("vada"), 8)


if __name__ == "__main__":
    unittest.main()
EOF
```
Commit it and push it:
```bash
git -C ~/chai-stall add -A
```
```bash
git -C ~/chai-stall commit -m "test: vada should be on the menu"
```
```bash
git -C ~/chai-stall push
```
Nothing else to press: the **webhook** starts a build within seconds (in a terminal: `kubectl -n cicd get pods -w`: a build Pod appears).
✔ The build goes **red at *Test*** (about 30 seconds) with `AssertionError: None != 8`. Nothing was built, pushed or deployed: the stages after it show *skipped due to earlier failure*. A broken change was stopped by a machine. ✖ No build started? → open the box at the end of this phase.

**4b. 🟢 Green: make it pass.** Add vada to the menu (one command edits the line and removes the backup copy `sed` makes):
```bash
sed -i.bak 's/"biscuit": 5}/"biscuit": 5, "vada": 8}/' ~/chai-stall/app/app.py && rm ~/chai-stall/app/app.py.bak
```
```bash
grep -n '^MENU' ~/chai-stall/app/app.py
```
✔ The line ends with `"biscuit": 5, "vada": 8}`. ✖ No `vada`? → the edit did not apply: open `~/chai-stall/app/app.py` in any editor and add `, "vada": 8` inside the `MENU = {...}` line near the top.
```bash
git -C ~/chai-stall commit -am "feat: add vada to the menu"
```
```bash
git -C ~/chai-stall push
```
The build goes through to **Approval** (about 1 minute). In Jenkins open the build and press **Ship it**, then:
```bash
curl -s -X POST 'localhost:8090/order?item=vada'
```
✔ `{"ok": true, "item": "vada", "price_inr": 8, "served_by": "chai-green-..."}` (the colour is whichever stall your signboard points at now: the blue/green release moved it to the idle one).
```bash
kubectl -n stall-prod get pods -o wide
```
```bash
helm history chai-green -n stall-prod
```
✔ A new revision (use `chai-blue` if your order was served by blue). ✔ Your `git push` reached production, and you never typed a deploy command.

<details><summary>🧯 No build started after the push?</summary>

1. Gitea → your repo → **Settings → Webhooks → the hook → Recent Deliveries**: a red delivery shows the reason.
2. Jenkins also **polls every ~2 minutes** as a safety net. Wait, or press **Build Now**.
3. `git remote -v` must show `localhost:3001`; `./cicd-observability/scripts/forward.sh status` must show the Git server door open.
</details>

## Phase 5: Release four ways and watch the change happen (45 min)

### 📖 The story
It is the night before Diwali. The chai stall has a new menu card and 2,000 customers arrive at 7 a.m. The owner must change the menu **while the stall is open**. In this phase you do it four ways and **watch it happen** in three places at once: the **Pods** (`kubectl`), the **signboard** (which stall gets customers) and the **real app in your browser**.

### 🧠 The idea in four lines
- Production has **two stalls**: `chai-blue` and `chai-green` (two Helm releases, **3 Pods each**). Only one has customers at a time: the *live* one. The other is *idle*.
- One **signboard** (the HTTPRoute `chai`) says what share of customers goes to each: `blue=100 green=0`, `60/40`, or `0/100`.
- A release = **start the idle stall with the new version, then move the signboard.** (Rolling and recreate replace the live stall's Pods in place instead.)
- Why 3 Pods? With one Pod you only see "old" jump to "new". With three you *see* it move.

| Way | In chai-stall words | Customers feel | Undo |
|---|---|---|---|
| **Blue/green** | build a second stall, taste its chai, then turn the signboard | nothing | turn it back: instant |
| **Rolling** | replace the cooks one at a time | old and new menu answer together for a while | `helm rollback` |
| **Recreate** | close the stall, change everything, reopen | **closed** for some seconds | redeploy |
| **Canary** | send 40 of 100 customers to the new stall first | a few, only if the new menu is bad | signboard back: instant |

---
## 🅰️ PART A: See what exists (do this BEFORE every experiment)
Open the doors first if you have not: `./cicd-observability/scripts/forward.sh start`. (Browser lab: expose ports **8081** Jenkins and **8090** the app.)

**A1. The Pods.** What is running in production?
```bash
kubectl -n stall-prod get pods
```
You will see one of two shapes. **Both are normal:**
```
First time (only blue exists):             After a few releases (both exist):
chai-blue-5987768b99-8xk2d   1/1  Running  chai-blue-f798c7db9-4lb8f     1/1  Running
chai-blue-5987768b99-d4tnq   1/1  Running  chai-blue-f798c7db9-bwfhn     1/1  Running
chai-blue-5987768b99-sq67h   1/1  Running  chai-green-7bd9c65c57-whl89   1/1  Running
                                           chai-green-7bd9c65c57-x2xp8   1/1  Running
```
(`chai-…-smoke   Completed` lines are the `helm test` runs: leave them.) Only 2 Pods per colour? That is a release from before the platform update: the **next release** creates 3 (the pipeline sets the size, you change nothing). If it still makes 2, refresh the platform scripts once: `git pull`, then `./cicd-observability/scripts/k8s-up.sh` (about a minute). **Which colour is live is NOT decided by this list:** the signboard (A3) tells you.

**A2. Which version does each stall run?**
```bash
kubectl -n stall-prod get deploy -o wide
```
Look at the **IMAGES** column: `localhost:30500/chai-stall:1.0.2` means **version 1.0.2**. (Do **not** read the version from `helm list`'s `APP VERSION` column: that is the chart's fixed number, always `1.0.0`.) 👉 **Write down:** blue runs ___, green runs ___.

**A3. The signboard.** Who gets the customers?
```bash
kubectl -n stall-prod get httproute chai -o jsonpath='{range .spec.rules[0].backendRefs[*]}{.name}={.weight} {end}'; echo
```
```
chai-blue=100 chai-green=0          (or)          chai-blue=0 chai-green=100
```
The colour with **100** is **live**; the other is **idle**. 👉 **Write down: live = ___, idle = ___.** A release always goes to the *idle* stall first, then the signboard moves, so in the experiments below read "live" and "idle" as *your* colours (the examples use blue live and green idle: if yours is the other way round, swap the words).

**A4. The real app, in your browser.** Open **http://localhost:8090** in a new tab. You see ☕ **Chai Stall** and a line:
```
version 1.0.2 · served by chai-blue-5987768b99-sq67h
```
Press **refresh** a few times: the Pod name changes between the three blue Pods (that is the load balancing). Click **Order chai**: it shows `200 {"ok": true, ...}`.
👉 **Write down:** live colour = ___ · version = ___. Keep this tab open: it is how you *feel* the release.

**A5. Your "what changed?" check: use it after EVERY release.** It does not care which colour is live. Three commands, one at a time:
```bash
kubectl -n stall-prod get deploy -o wide
```
✔ The **IMAGES** column is the version each colour runs. ✖ Nothing new? → the build did not reach *Release to production*: read the build's Console Output.
```bash
helm history chai-blue -n stall-prod | tail -3
```
```bash
helm history chai-green -n stall-prod | tail -3
```
✔ The newest **UPDATED** time (compare with `date`) is the colour that changed; its newest row says `deployed`. ✖ Neither moved → see the ✖ above.

**A6. Start the live views** (leave both running, each in its own terminal):
```bash
kubectl -n stall-prod get pods -w                     # Terminal A: Pods appear, become Ready, disappear
```
```bash
while true; do kubectl -n stall-prod get httproute chai -o jsonpath='{range .spec.rules[0].backendRefs[*]}{.name}={.weight} {end}'; echo; sleep 2; done     # Terminal B: the signboard, every 2 s
```

---
## 🅱️ PART B: Start a release in Jenkins (the same for all four ways)
1. Open **http://localhost:8081** (login `admin` / `z2h-jenkins`). Browser lab: the port 8081 link.
2. Click the **chai-stall** folder, then **ci-cd**.
3. In the left menu click **Build with Parameters**.
4. Fill the form:

| Field | What it does | For this phase |
|---|---|---|
| **STRATEGY** | the dropdown: `bluegreen`, `canary`, `rolling`, `recreate` | pick the experiment's way |
| **CANARY_PERCENT** | share of customers for the new version (canary only) | `40` for the canary |
| **INJECT_BUG** | tick = this release is broken (30% of orders fail) | **off** except in 5.5 |
| **SCAN_MODE** | the image scan | leave `report` |
| **REQUIRE_APPROVAL** | tick = the build stops and waits for you to press **Ship it** | **untick** to go faster |

5. Click **Build**. Then click the new build number (**#N**) in *Build History* and **Console Output** (or **Stage View**) to follow it.

> ✅ **Did my build reach production?** Open the build's **Console Output**: the last lines say `✅ 1.0.N is live in stall-prod`. If the build is still running, or went red *before* the stage *Release to production*, **production did not change**, so there is nothing to see. And you do **not** need to change any code: every build gets a new number `1.0.N`, which makes a new image and a new release by itself.

> ⏳ **Be patient: nothing changes in production for the first few minutes.** The build first tests, builds the image, scans it and deploys to *staging*. Production changes only in the **last stage, *Release to production***. Keep Terminals A and B and the browser tab ready for that moment. Build **#N** produces version **`1.0.N`**: that number is what you will see in the browser.

---
## 🧪 5.1 Blue/green: build the second stall, then turn the signboard
**Do Part A first.** (Examples below: blue live, green idle. Yours may be the other way round: swap the colour names.)
**Part B with:** `STRATEGY=bluegreen`, `INJECT_BUG` off.
🔮 **Predict:** at the moment of the flip, does the browser ever show an error? Will one refresh say *blue* and the very next say *green*?

**Watch it (when the console reaches *Release to production*):**
1. **Terminal A:** three new Pods `chai-green-…` appear: `Pending` → `ContainerCreating` → `Running 1/1`. A `chai-green-smoke` Pod runs and ends `Completed` (that is `helm test`: tasting the new stall's chai). The three `chai-blue-…` Pods **do not move**.
2. **Terminal B:** still `chai-blue=100 chai-green=0` while green starts... then, in one step, `chai-blue=0 chai-green=100`.
3. **Browser tab:** keep pressing **refresh**. Before the flip: `version 1.0.2 · served by chai-blue-…`. After the flip: `version 1.0.N · served by chai-green-…`. **Never an error page.** Click **Order chai**: always `200`.

**Check after:**
```bash
kubectl -n stall-prod get pods            # 3 chai-blue + 3 chai-green: both stalls exist (6 Pods)
kubectl -n stall-prod get deploy -o wide  # IMAGES: the IDLE colour you released to now runs the NEW version, the live one the old
helm history chai-green -n stall-prod | tail -3   # a new revision on the colour that was idle (run it for chai-blue too if blue was the idle one)
```
**Undo (instant):** Jenkins home → **chai-stall → Operations → ops-rollback → Build with Parameters → Build**. Terminal B returns to `chai-blue=100 chai-green=0`; refresh the browser: *blue* again, no error.
🧠 **Takeaway:** the new stall was started and tested **before** any customer saw it, and the old one is still warm for an instant undo. The price: **double the Pods** while both exist. Give the memory back: **Operations → ops-retire → Build with Parameters → Build** (scales the idle stall to 0).

---
## 🧪 5.2 Rolling: replace the cooks one at a time
**Do Part A first.** **Part B with:** `STRATEGY=rolling`.
🔮 **Predict:** will old and new versions answer **at the same time**? Will the colour change?

**Watch it:**
1. **Terminal A:** a **fourth** Pod appears (`maxSurge 1`: one extra at a time) and becomes `1/1`; only then does an old Pod go `Terminating` (`maxUnavailable 0`: a Ready Pod is never removed before its replacement is Ready). Then the next one, then the next: 3 → 4 → 3.
2. **Terminal B:** unchanged (the signboard is not touched; the live stall is updated *in place*).
3. **Browser tab:** refresh repeatedly during the rollout: for a short time **both** `version 1.0.2` and `version 1.0.N` appear (old and new Pods answer together), with the **same colour**. At the end only the new version. No error page.

**Check after:**
```bash
kubectl -n stall-prod get deploy -o wide                                                          # IMAGES: the LIVE colour now runs the new version
helm history chai-green -n stall-prod | tail -3     # a NEW revision on the LIVE colour only (use chai-blue if blue is live)
```
👀 **You should see:** rolling updates **the live colour in place**. If green is live, then `chai-green` has a new revision (`superseded` for the old one, `deployed` for the new) and `chai-blue` is **unchanged**. (That is why looking at the wrong colour shows "nothing happened".)
**Undo:** `helm rollback chai-green -n stall-prod` (use `chai-blue` if blue is the live one): itself a rolling update, watch Terminal A.
🧠 **Takeaway:** no extra stall and no downtime, but for a while **two versions answer at once**, and a bad version reaches **real customers** while it rolls out.

---
## 🧪 5.3 Recreate: close the stall, change everything, reopen
**Do Part A first.** **Part B with:** `STRATEGY=recreate`.
🔮 **Predict:** what will the browser show for a few seconds?

**Watch it:**
1. **Terminal A:** all three old Pods go `Terminating` **first**; only then new Pods appear (`ContainerCreating` → `Running`).
2. **Browser tab:** refresh repeatedly: during the gap you get an **error page** (for example `no healthy upstream` or a 503); then the new version answers.
3. **How long was the outage?** Run this in a third terminal *before* pressing Build, then count the `✖ FAILED` lines (each is half a second):
```bash
while true; do curl -sf -m 2 localhost:8090/api/info | sed -E 's/.*"version": "([^"]*)", "hostname": "(chai-[a-z]+)-.*/\2 v\1/' | grep . || echo "✖ FAILED"; sleep 0.5; done
```
**Undo:** release again with another way.
🧠 **Takeaway:** the simplest and cheapest way, and the only one with a **guaranteed outage**. Right when two versions *cannot* run together (a one-time data migration, a dev environment). Wrong for a stall that is open.

---
## 🧪 5.4 Canary: ask 40 customers first
**Do Part A first** (do 5.1's `ops-retire` earlier if memory is tight). **Part B with:** `STRATEGY=canary`, `CANARY_PERCENT=40`, `INJECT_BUG` off.
🔮 **Predict:** how many of 10 refreshes show the new colour? What happens after the check?

**Watch it:**
1. **Terminal A:** the idle colour's 3 Pods start (`1/1`), plus a smoke Pod `Completed`.
2. **Jenkins console:** `canary: deploying 1.0.N to chai-green and sending 40% of traffic to it`, then `canary soak: the 60/40 split stays for 30 s (refresh the app now ...)` (the platform waits 30 seconds on purpose, so you can refresh), then a check sends 100 orders **straight to the new stall**: `...: 0 failed of 100 requests = 0% (limit 5%)`, then `promoted: 100% of traffic to chai-green`.
3. **Terminal B:** `chai-blue=60 chai-green=40` for about 20 to 40 seconds, then `chai-blue=0 chai-green=100`.
4. **Browser tab:** during the 40% window press **refresh** 10 times: about **4 of 10** say the new colour and version, the rest the old. Afterwards always the new one.

🧠 **Takeaway:** the change went to a *slice* of customers first and a **machine** decided to promote it. **Undo:** **Operations → ops-rollback**.

---
## 🧪 5.5 A bad release, three ways (the experiment that matters)
Same broken release (**tick `INJECT_BUG`**: 30% of orders fail) through three ways, one after another. **Do Part A before each.** In the browser, **click *Order chai* about 10 times** whenever the new version is serving: a broken stall shows `500` in some clicks.

| Run | Part B with | Jenkins console | In your browser |
|---|---|---|---|
| **A** | `canary`, `40`, `INJECT_BUG` | `...: 31 failed of 100 requests = 31% (limit 5%)` → `canary removed: 100% of traffic back to chai-blue` → **red**: *The canary failed its health check: rolled back automatically.* | for under a minute, ~4 in 10 refreshes show the new colour and some **Order chai** clicks show `500`; then back to old and clean |
| **B** | `bluegreen`, `INJECT_BUG` | `chai-green fails its health check: NOT flipping traffic (production is unchanged)` → **red** | **nothing ever changes**: still the old colour and version, `200` every time |
| **C** | `rolling`, `INJECT_BUG` | **red**: the release is rolled back | during the rollout the new Pods serve real customers: **some Order clicks show `500`** before the rollback |

(Your numbers differ: about 30 of 100 is the point.)
**Check after each run:** Terminal B (the signboard is back on the old colour), and the A5 check above (a failed release shows `failed`, then `rolled back` or `superseded`). **Clean up:** **Operations → ops-retire**.
🧠 **Takeaway:** the earlier the check, the fewer customers are hurt. Blue/green checks *before* customers; canary on a *few*; rolling when *everyone* is already on it.

---
### 📊 Fill in what you saw
| Way | What the browser showed during the change | Extra Pods while releasing | Undo |
|---|---|---|---|
| Blue/green | | +3 | instant (`ops-rollback`) |
| Rolling | | +1 (3 → 4 → 3) | a minute (`helm rollback`) |
| Recreate | | 0 | a minute |
| Canary | | +3 | instant, or automatic if the check fails |

### 🧠 Which would you choose? (answer first, then open)
1. A tiny internal tool, 3 users, nobody cares for 30 seconds.
2. A payment page on festival day. Memory is no problem.
3. A big change where you are not sure it is good, and you have many customers.
4. A database migration that old code cannot read.
<details><summary>Answers</summary>

1. **Recreate**: simplest and cheapest. 2. **Blue/green**: the flip is invisible and undo is instant. 3. **Canary**: let a few customers and a machine find the problem first. 4. **Recreate** (or a planned maintenance window): two versions must never run together.
</details>

### 🔧 The Operations buttons, and the script behind them
Jenkins → chai-stall → **Operations** has `ops-status`, `ops-state`, `ops-promote`, `ops-rollback`, `ops-retire`. They run [`k8s-deploy.sh`](../../k8s/pipeline/k8s-deploy.sh) as the pipeline's own ServiceAccount. **Read that script once** (about 190 lines of `helm` and `kubectl`): you now know what each branch does. There is no magic in a deployment strategy: it is **which weights, when**.

### ✅ Check yourself, then clean up
```bash
./cicd-observability/projects/ship-it/scripts/verify.sh 5
```
It wants at least two image versions built and at least one **failed** build (you made several on purpose). Clean up: **Operations → ops-retire → Build with Parameters → Build**, then press `Ctrl+C` in Terminals A and B.

## Phase 6: Break it on purpose (30 min)
### 📖 The story
A pipeline you have never seen **fail** is a pipeline you do not trust. The chai-stall owner has seven guards at seven doors. Today you try to sneak a mistake past each one, and you watch the **right guard** stop you. The earlier a guard stops a mistake, the cheaper it is.

### 🪟 How every break works (the same four steps)
1. **Break:** run the commands shown. They change files in `~/chai-stall` (your own repo) and end with a commit and a push.
2. **Watch:** a build starts by itself within seconds (the webhook). Open Jenkins → **chai-stall → ci-cd** and look at the stage view, and keep `kubectl -n cicd get pods -w` in a terminal.
3. **Check:** the `kubectl` / `helm` commands shown.
4. **Undo** (two commands; the second starts a green build that waits at *Approval*: press **Ship it** or just leave it):
```bash
git -C ~/chai-stall revert --no-edit HEAD
```
```bash
git -C ~/chai-stall push
```

### 🧪 6.1 A failing test → the *Test* guard
You already did this in **Phase 4a**: the build went red at **Test** and nothing was built.

### 🧪 6.2 A leaked secret → the *Secret scan* guard
```bash
printf '\nAPI_KEY = "AKIAABCDEFGHIJKLMNOP"\n' >> ~/chai-stall/app/app.py
```
```bash
git -C ~/chai-stall commit -am "oops"
```
```bash
git -C ~/chai-stall push
```
🔮 **Predict:** which stage goes red? Does anything reach staging?
👀 **Watch:** the build goes **red at *Secret scan***. Its log prints the matching line (`app/app.py:...: API_KEY = "AKIA..."`) and then `✖ possible secret(s) found above.` The stages after it are skipped.
✅ **Check:** nothing changed in the cluster: `helm list -n stall-staging` shows the same revision as before this build.
🔙 **Undo:** the two undo commands above.
🧠 A key in Git is already stolen the moment it is pushed. The guard's job is to stop it **before an image is built** with it inside. *(The Kubernetes scenario it echoes: S4.2.)*

### 🧪 6.3 A manifest the cluster would refuse → the *Chart: lint + ask the API server* guard
```bash
sed -i.bak '/^      securityContext:/,/seccompProfile/d' ~/chai-stall/chart/chai-stall/templates/deployment.yaml && rm ~/chai-stall/chart/chai-stall/templates/deployment.yaml.bak
```
```bash
git -C ~/chai-stall commit -am "remove the pod securityContext"
```
```bash
git -C ~/chai-stall push
```
(That deletes the three Pod-level `securityContext` lines. ✔ The commit says `1 file changed, 3 deletions(-)`.)
🔮 **Predict:** will an image even be built?
👀 **Watch:** **red at *Chart: lint + ask the API server***, with `violates PodSecurity "restricted"` in the log: the cluster itself said no, before anything was built.
✅ **Check:** `kubectl get ns stall-staging stall-prod --show-labels | grep pod-security` shows the namespaces **enforce** `restricted`: that is who refused.
🔙 **Undo:** the two undo commands above. *(Echoes S4.5 / Lab K16.)*

### 🧪 6.4 An image that runs as root → caught in staging
```bash
sed -i.bak '/^USER 10001/d' ~/chai-stall/app/Dockerfile && rm ~/chai-stall/app/Dockerfile.bak
```
```bash
git -C ~/chai-stall commit -am "drop the non-root user"
```
```bash
git -C ~/chai-stall push
```
🔮 **Predict:** this time the build gets further. How far?
👀 **Watch:** the image **builds and is pushed**, then **red at *Deploy to staging***. In another terminal:
```bash
kubectl -n stall-staging get pods                     # the new Pod: CreateContainerConfigError
kubectl -n stall-staging describe pod -l app.kubernetes.io/name=chai-stall | tail -12
```
You should see `container has runAsNonRoot and image will run as root`. The pipeline prints this **evidence first**, then rolls the release back.
✅ **Check:** `helm history chai-stall -n stall-staging` (Helm's diary: `failed`, then `rolled back` or `superseded`) and `kubectl -n stall-staging get pods` (the good Pod is serving again).
🔙 **Undo:** the two undo commands above. *(This is exactly Scenario S4.5.)*

### 🧪 6.5 A typo in the image name → caught in staging
```bash
sed -i.bak "s|localhost:30500/chai-stall'|localhost:30500/chai-stal'|" ~/chai-stall/Jenkinsfile && rm ~/chai-stall/Jenkinsfile.bak
```
```bash
git -C ~/chai-stall commit -am "typo in the image name"
```
```bash
git -C ~/chai-stall push
```
🔮 **Predict:** does the image get built? Which Pod state will you see?
👀 **Watch:** the image builds fine (the build uses another variable), then **red at *Deploy to staging***: `kubectl -n stall-staging get pods` shows `ErrImagePull` then `ImagePullBackOff`; `describe pod` shows `Failed to pull image ... chai-stal`. Evidence is printed, then the release rolls back.
🔙 **Undo:** the two undo commands above. *(Echoes S1.2.)*

### 🧪 6.6 A buggy release → the *canary* guard
This is **Phase 5.5**: release with `INJECT_BUG` ticked and watch the automatic rollback.

### 🧪 6.7 A robot asking for too much → the API server's *RBAC* guard
No commit needed:
```bash
kubectl -n kube-system get pods --as=system:serviceaccount:cicd:jenkins-agent
```
🔮 **Predict:** can the pipeline's own account look at other namespaces?
👀 **You should see:** `Error from server (Forbidden): pods is forbidden: User "system:serviceaccount:cicd:jenkins-agent" cannot list resource "pods" ... in the namespace "kube-system"`.
✅ **Check the other side:** `kubectl auth can-i create deployments -n stall-prod --as=system:serviceaccount:cicd:jenkins-agent` prints `yes`. Least privilege: it may do its job in `stall-prod` and nothing else. *(Echoes S4.4 / Lab K14.)*

### 📊 Rank the guards
Which guard caught each break, and **when**? Fill in:
| Break | Caught at | What it cost |
|---|---|---|
| 6.3 manifest | chart check | seconds |
| 6.2 secret | secret scan | seconds |
| 6.4 root, 6.5 typo | deploy to staging | a few minutes, **no customer** |
| 6.6 bug | canary in production | a few percent of customers, for under a minute |

The earlier the guard, the cheaper the mistake.

## Phase 7: Extend the factory (20 min)
Do **at least two**. Each one: **do → see → undo**. They all change files in your repo `~/chai-stall` (full paths below, no `cd` needed). Every `git push` also starts a normal build of `chai-stall → ci-cd`; if it stops at **Approval**, press **Ship it** (or leave it: it gives up after 10 minutes) so later builds are not held up.
**The undo is always the same two commands** (add `HEAD~1` after `HEAD` if you pushed two changes):
```bash
git -C ~/chai-stall revert --no-edit HEAD
```
```bash
git -C ~/chai-stall push
```

### 🧩 7.1 A new check that you wrote (no Jenkinsfile change)
```bash
python3 - ~/chai-stall/pipeline-config.json <<'PY'
import json, sys
f = sys.argv[1]; d = json.load(open(f))
d["checks"].append({"name": "no TODOs", "container": "tools", "cmd": "! grep -rn TODO app/app.py"})
json.dump(d, open(f, "w"), indent=2)
PY
```
```bash
git -C ~/chai-stall commit -am "check: no TODOs"
```
```bash
git -C ~/chai-stall push
```
👀 **See:** Jenkins → chai-stall → **dynamic-checks → Build Now**. ✔ The stage view shows a new parallel stage **no TODOs**, green (measured: stages `unit tests`, `secret scan`, `chart lint`, `no TODOs`). Now add a TODO and run it again:
```bash
printf '# TODO: fix later\n' >> ~/chai-stall/app/app.py
```
```bash
git -C ~/chai-stall commit -am "add a TODO"
```
```bash
git -C ~/chai-stall push
```
✔ **dynamic-checks → Build Now** again: **no TODOs goes red**, the other three stay green. 🔙 Undo both changes (the two commands at the top of this phase, with `HEAD HEAD~1`:  `git -C ~/chai-stall revert --no-edit HEAD HEAD~1`). ([C03](../../C03-job-dsl-dynamic/README.md))

### 🧩 7.2 A new button
```bash
sed -i.bak "s/'retire'\]/'retire', 'analyse']/" ~/chai-stall/jenkins/jobs/ops.groovy && rm ~/chai-stall/jenkins/jobs/ops.groovy.bak
```
```bash
git -C ~/chai-stall commit -am "button: analyse"
```
```bash
git -C ~/chai-stall push
```
👀 **See:** Jenkins → **00-seed → Build Now** (about 10 seconds); then **chai-stall → Operations** lists a new **ops-analyse**. Click it → **Build with Parameters → Build**. ✔ The console ends `no canary is running` and `Finished: SUCCESS` (that is what `k8s-deploy.sh analyse` answers when no canary exists). (A brand-new *action* means changing platform logic in the course repo's `k8s/pipeline/k8s-deploy.sh`, then `k8s-up.sh`.)

### 🧩 7.3 Autoscaling (Lab K13)
```bash
./scripts/install-metrics-server.sh
```
✔ `✔ metrics-server works` (the autoscaler needs numbers). Now switch it on in your chart:
```bash
printf 'autoscaling:\n  enabled: true\n  minReplicas: 3\n  maxReplicas: 6\n' >> ~/chai-stall/chart/chai-stall/values-prod.yaml
```
```bash
git -C ~/chai-stall commit -am "autoscaling on"
```
```bash
git -C ~/chai-stall push
```
The push starts a build; press **Ship it** at *Approval*. When it is green:
```bash
kubectl -n stall-prod get hpa
```
👀 **See:** one line for the colour that was just released, for example `chai-blue   Deployment/chai-blue   cpu: <unknown>/70%   3   6   3`. (`<unknown>` for the first minute, then a real percentage like `2%/70%`: the HPA keeps 3 to 6 Pods by CPU.) 🔙 Undo with the two commands at the top and release again.

### 🧩 7.4 A drain that cannot hurt (Lab K17)
Needs **two or more nodes**. On a one-node cluster (kind, Docker Desktop, minikube defaults) draining also removes your Jenkins: **skip this one there.** Production has a PodDisruptionBudget (`minAvailable: 1`). In one terminal run the customer loop from Phase 5 (Terminal B). In another:
```bash
kubectl get nodes
```
```bash
kubectl drain NODE-NAME --ignore-daemonsets --delete-emptydir-data
```
(replace `NODE-NAME` with a worker node's name from the first command). 👀 **See:** the drain moves Pods one by one (it **waits** rather than take the last Pod) and the customer loop shows **no `✖ FAILED`**. 🔙 `kubectl uncordon NODE-NAME`.

### 🧩 7.5 A network rule (Lab K15)
Production already has a NetworkPolicy. Try to reach it from outside (the `default` namespace):
```bash
kubectl run t --rm -it --image=curlimages/curl -n default --restart=Never -- curl -m 3 chai-blue.stall-prod
```
✔ It **times out** (`curl: (28) ... timed out`): refused by the policy. (A `would violate PodSecurity` warning line above it is only a warning.) Now from the allowed side (the `cicd` namespace):
```bash
kubectl run t --rm -it --image=curlimages/curl -n cicd --restart=Never -- curl -m 3 chai-blue.stall-prod
```
✔ It answers with the app's page. 🧠 *Why is `cicd` allowed and `default` not?* (Read `~/chai-stall/chart/chai-stall/templates/networkpolicy.yaml`.)

### 🧩 7.6 A new stage that guards image size
Add a stage that fails the build if the image is over 150 MB (157286400 bytes). One command puts it just before *Deploy to staging*:
```bash
python3 - ~/chai-stall/Jenkinsfile <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
new = "    stage('Image size') {\n      steps { sh 'test $(stat -c %s out/image.tar) -lt 157286400' }\n    }\n\n"
marker = "    stage('Deploy to staging') {"
open(p, "w").write(s.replace(marker, new + marker, 1))
PY
```
```bash
git -C ~/chai-stall commit -am "stage: image size"
```
```bash
git -C ~/chai-stall push
```
✔ The build shows a new stage **Image size**, green (the Chai Stall image is far below 150 MB). Now make the limit tiny so it must fail:
```bash
sed -i.bak 's/-lt 157286400/-lt 1000/' ~/chai-stall/Jenkinsfile && rm ~/chai-stall/Jenkinsfile.bak
```
```bash
git -C ~/chai-stall commit -am "stage: tiny limit"
```
```bash
git -C ~/chai-stall push
```
✔ **Image size goes red** and *Deploy to staging* is skipped. 🔙 Undo the tiny limit with the two commands at the top; the stage stays (green again).

## Phase 8: The same pipeline on GitHub Actions or GitLab CI (30 min)
Jenkins is one CI. Most teams today run **Git-hosted CI**. Follow [**C01**](../../C01-git-based-ci/README.md) Steps 2 to 4 with your fork: [`.github/workflows/chai-stall-ci.yml`](../../../.github/workflows/chai-stall-ci.yml) runs tests on three Python versions, unit-tests the alert rules, builds and scans the image and publishes it to GHCR, with deploy jobs behind **environments** and approvals. For GitLab, copy [`ci-examples/gitlab-ci.yml`](../../ci-examples/gitlab-ci.yml). Where the Jenkins pipeline ends with `helm upgrade` into *your* cluster, a hosted runner needs credentials to reach a cluster: that is the one real step you would add in a company (a short-lived token or OIDC, never a kubeconfig in a variable).

**Deliverable:** a green and a red run, and this table filled in:

| Concept | Jenkins (this project) | GitHub Actions | GitLab CI |
|---|---|---|---|
| pipeline file | `Jenkinsfile` | | |
| a parallel step | `parallel { }` | | |
| a manual approval | `input` | | |
| a secret | credential bound to env | | |
| a build artifact | `archiveArtifacts` | | |
| the build environment | a Pod from `ci/pod.yaml` | | |

<details><summary>Check the table</summary>

| Concept | Jenkins | GitHub Actions | GitLab CI |
|---|---|---|---|
| pipeline file | `Jenkinsfile` | `.github/workflows/*.yml` | `.gitlab-ci.yml` |
| a parallel step | `parallel { }` | jobs without `needs`, `strategy.matrix` | same stage, `parallel:matrix` |
| a manual approval | `input` | `environment` with required reviewers | `when: manual` |
| a secret | `withCredentials` / env from a Secret | `secrets.NAME` | masked CI/CD variable |
| a build artifact | `archiveArtifacts` | `actions/upload-artifact` | `artifacts: paths:` |
| the build environment | a Pod from `ci/pod.yaml` | `runs-on:` (a fresh VM) | `image:` + a runner |
</details>

## Phase 9: Clean up (5 min)
Want to **watch your releases on a dashboard and be paged when they fail**? Do [See Everything](../see-everything/README.md) *before* cleaning up.
```bash
./cicd-observability/projects/ship-it/scripts/cleanup.sh
```
It asks `Continue? [y/N]`: type `y` and press Enter (add `-y` to skip the question). ✔ It ends with `✔ Clean: nothing from Ship It is left in the cluster.` It removes Jenkins, the Git server, the registry, staging and production, **and** your folder `~/chai-stall`, but only if that folder really is your copy of the Chai Stall (it never touches another folder with that name). Safe to run twice. Want to keep your code? Add `--keep-repo`:
```bash
./cicd-observability/projects/ship-it/scripts/cleanup.sh --keep-repo
```
The mail catcher and Envoy Gateway stay (other projects use them): `kubectl delete ns mail envoy-gateway-system` removes those too.

---

## 🔥 When the pipeline fails, it is a scenario you have solved
| The pipeline says… | Look with… | It is… |
|---|---|---|
| build Pod stays `Pending` | `kubectl -n cicd describe pod` ("Insufficient cpu/memory") | **S1.1** requests too big for the cluster |
| `ImagePullBackOff` for `localhost:30500/...` | `kubectl describe pod`; is the registry up? right tag? who pulls from where? | **S1.2** |
| release `CrashLoopBackOff` | `kubectl logs --previous` | **S1.3** |
| `helm test` can't reach the Service | `kubectl get endpoints` | **S3.1** no endpoints (selector ≠ labels) |
| `CreateContainerConfigError … runAsNonRoot` | `kubectl describe pod` | **S4.5** |
| `Forbidden … serviceaccount jenkins-agent` | `kubectl auth can-i … --as=…` | **S4.4** RBAC |
| registry/Gitea Pod `Pending` with a PVC | `kubectl get pvc,sc` | **S4.3** no StorageClass |
| rollout never finishes | `kubectl rollout status` / `helm history` | **S5.4** bad rollout |
| Pod `OOMKilled` | `kubectl describe pod` (`Last State`) | **S5.5** |
| `exceeded quota` | `kubectl describe quota` | **S6.2** |
| `kubectl apply` "worked" but nothing changed | wrong namespace / context | **S6.1** |

## ✅ Definition of done (self-assessment)
- [ ] The platform runs in **my cluster**; I can say what every Pod in `cicd` is for
- [ ] A `git push` to **my** repo reached production without me typing a deploy command
- [ ] I watched a build **Pod appear and disappear**, and I know which container did which stage
- [ ] I can explain the two registry names, and why the node uses `localhost:30500`
- [ ] I used `helm history`, `helm rollback` or the weights to go back, and checked with `kubectl`
- [ ] I saw the pipeline fail for a test, a secret, a rejected manifest, a root image, a bad image name and a bad canary, and matched each to a scenario
- [ ] I measured an outage (recreate) against none (rolling, blue/green)
- [ ] The same code ran through a Git-hosted CI
- [ ] `verify.sh` prints all ✔

## 🧯 Troubleshooting
| Symptom | Cause and fix |
|---|---|
| `k8s-up.sh` says "no default StorageClass" | normal on kubeadm / Killercoda-style clusters. It switches the registry and Git server to `emptyDir` (no volume needed). They then lose their data if their Pod restarts: re-run the pipeline / `new-app-repo.sh`. For real volumes, install a StorageClass (Lab K10) and run `k8s-up.sh` again |
| `k8s-up.sh` hangs on the registry / `kubectl -n cicd get pvc` shows `Pending` | you ran an older `k8s-up.sh` without a StorageClass: press Ctrl+C, `git pull`, run `k8s-up.sh` again (Scenario S4.3) |
| `k8s-up.sh` is slow | the first run pulls ~2 GB of images and Jenkins plugins: wait; `kubectl -n cicd get pods` shows progress |
| `k8s-up.sh`: Jenkins "did not finish installing" | `kubectl -n cicd logs jenkins-0 -c jenkins \| tail -30` (plugins download needs internet); run the script again |
| build Pod `ImagePullBackOff` for `gcr.io/kaniko-project/...` | the node cannot reach gcr.io: check the node's internet / proxy (on kind, `./scripts/load-image.sh` can preload images) |
| `forward.sh start` shows `○ jenkins stopped` (or production) | it now prints kubectl's own reason and a hint under each stopped door. Usual causes: the Pod is not Ready yet (`kubectl -n cicd get pods`: `jenkins-0` must be `2/2 Running`), or that local port is taken. Fix it, then run `forward.sh start` again. Logs: `/tmp/z2h-forward-<name>.log` |
| In a Killercoda / iximuz lab the URLs do not open | the lab's browser cannot see `127.0.0.1` inside the VM. `forward.sh start --lab` (automatic for user `laborant`) listens on `0.0.0.0`; then expose the port with the lab's port feature (see the box in Phase 2) |
| Jenkins answers **403 No valid crumb** to *Build Now* behind a proxy / lab | an old Jenkins version: this course pins Jenkins 2.580, which does not do this. Run `./cicd-observability/scripts/k8s-up.sh` again, then `kubectl -n cicd delete pod jenkins-0` |
| a fix was merged into the course repo but your pipeline still behaves the old way | stage logic is platform-owned: `git pull` in the course repo, then `./cicd-observability/scripts/k8s-up.sh` (it republishes the ConfigMap `z2h-pipeline`; the next build uses it). Only a change to the *shape* of the pipeline (the `Jenkinsfile` itself) needs a new repo: `new-app-repo.sh ~/chai-stall2` |
| `Deploy to staging` is red | the log now prints **the evidence before rolling back**: scroll to the `──── ` sections (Helm's message, Deployment and Pods, events, ReplicaSet conditions, container logs). `ReplicaSet conditions: FailedCreate … violates PodSecurity` = the namespace refused the Pod (S4.5); `Failed to pull image` = S1.2; `0/1 nodes are available` = S1.1 |
| `forward.sh` says staging was skipped | normal before the first pipeline run: nothing is deployed in `stall-staging` yet |
| `new-app-repo.sh`: cannot reach `localhost:3001` | `./cicd-observability/scripts/forward.sh start`; is port 3001 used by something else? |
| `git push`: `rejected (fetch first)` or `no upstream branch` | an earlier run of `new-app-repo.sh` left a *different* history on the Git server (it's disposable: your lab Git server only). Replace it with yours: `git -C ~/chai-stall push -u --force origin main`. (`new-app-repo.sh` now does this itself and says so.) Jenkins builds whatever is on the server, so until this push succeeds it keeps building the OLD copy |
| `git push` asks for a password | the remote has the lab login in the URL (`git remote -v`); if you cloned another way use `z2h` / `z2h-gitea-pass` |
| Jenkins build: `No Kubernetes cloud was found` | Jenkins was installed without the chart's defaults: re-run `k8s-up.sh` |
| `Scan image (Trivy)` is red | open the stage's log: usually the scanner cannot download its database from `mirror.gcr.io` / `ghcr.io` (a lab with restricted egress). Re-run with `SCAN_MODE=report` (never blocks) or `skip`. A *finding* (a CRITICAL CVE) is different: fix it by building on a newer base image |
| `helm upgrade` times out in staging | the Pod is not Ready: `kubectl -n stall-staging describe pod`; the build log already shows the evidence (the `──── ` sections) and the release was rolled back; see the scenario table above |
| production `curl` returns nothing | is the door open (`forward.sh status`)? is the Gateway proxy up (`kubectl -n envoy-gateway-system get pods`)? is any release in `stall-prod`? |
| Canary check says `000` for every request | the build Pod cannot reach `chai-<colour>.stall-prod.svc.cluster.local`: the NetworkPolicy must allow namespace `cicd` (it does by default); did you edit it? |
| Start over | `./cicd-observability/scripts/k8s-down.sh -y && ./cicd-observability/scripts/k8s-up.sh` |
| Test the whole thing automatically | `./cicd-observability/scripts/k8s-selftest.sh` (about 15 minutes) |

## 💼 For your CV / portfolio
> *Built a Kubernetes-native CI/CD platform: Jenkins (Configuration as Code, Job DSL, declarative pipelines with per-build Pods), Gitea webhooks, daemonless image builds with Kaniko, an in-cluster registry, Helm releases with atomic rollback, Pod Security `restricted` and least-privilege RBAC as deployment gates, and blue/green, rolling, recreate and canary releases driven by Gateway API traffic weights with automated canary analysis and rollback.*

➡️ Next: [🏁 See Everything](../see-everything/README.md)
