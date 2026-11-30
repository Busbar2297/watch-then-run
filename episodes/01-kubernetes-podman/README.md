# Episode 01 · Kubernetes & Podman

[العربية](README.ar.md) · [Watch Docker vs. Podman](https://www.youtube.com/watch?v=hbJu300F_u0) · [Episode index](../../README.md)

**Beginner · about 25 minutes after setup.** Run Nginx in Podman, then use the same image reference in a Kubernetes Deployment. Predict what happens when you stop the local container or delete the Kubernetes Pod. The video introduces Docker and Podman; the Kubernetes experiment is the lab extension.

## Before you start

Use Bash, Podman, kubectl, curl, and a disposable local Kubernetes cluster such as [Minikube](https://minikube.sigs.k8s.io/docs/start/). On Windows or macOS, check [Podman machine](https://docs.podman.io/en/latest/markdown/podman-machine.1.html) if using Podman from the host. The Podman runtime and cluster nodes need access to the registry on first pull. Run the commands from this episode directory. Do not use a production context.

An **image** is the package; a **container** is a running instance. A Kubernetes **Pod** is the unit a cluster runs. A **Deployment**, through a **ReplicaSet**, keeps the requested number of Pods. A **Service** gives the app a stable address inside the cluster.

## 1. Stop the local container

```bash
podman run -d --name fbv01-nginx -p 127.0.0.1:8080:80 docker.io/library/nginx:alpine
curl -fsS http://127.0.0.1:8080/ | grep -F 'Welcome to nginx'
podman stop fbv01-nginx
podman ps -a --filter name=fbv01-nginx
curl -fsS --max-time 3 http://127.0.0.1:8080/
```

The first request should reach Nginx; retry if it is still starting. The second request should fail. The stopped container still exists, but in this setup nothing is keeping a replica running. [Podman run reference](https://docs.podman.io/en/latest/markdown/podman-run.1.html)

## 2. Run the same app in Kubernetes

Check the context list. Use the name of your intended **local** context. Stop if the namespace already exists or if creation fails. All Kubernetes commands below explicitly target this context.

```bash
kubectl config get-contexts
ctx=minikube
kubectl --context "$ctx" get nodes
kubectl --context "$ctx" create namespace fbvideos-lab01
kubectl --context "$ctx" -n fbvideos-lab01 apply -f deployment.yaml
kubectl --context "$ctx" -n fbvideos-lab01 rollout status deployment/lab-web --timeout=120s
kubectl --context "$ctx" -n fbvideos-lab01 port-forward svc/lab-web 8081:80
```

In a second terminal, run `curl -fsS http://127.0.0.1:8081/ | grep -F 'Welcome to nginx'`. Expect the same Nginx page. Press **Ctrl+C** in the first terminal to close the port-forward; the app stays up inside the cluster.

## 3. Delete one Pod and watch the replacement

In the first terminal, list the Pod and note its name. Replace `POD_NAME` with that name, without changing the context or namespace.

```bash
kubectl --context "$ctx" -n fbvideos-lab01 get pods -l app=lab-web
kubectl --context "$ctx" -n fbvideos-lab01 delete pod POD_NAME
kubectl --context "$ctx" -n fbvideos-lab01 get pods -l app=lab-web -w
```

Expect a Pod with a **new name** to reach `1/1 Running`. The ReplicaSet restores the desired count; it does not bring the old Pod back. One replica can still mean downtime. Stop the watch with **Ctrl+C**, rerun the port-forward and check the page again. [Deployments](https://kubernetes.io/docs/concepts/workloads/controllers/deployment/) · [Services](https://kubernetes.io/docs/concepts/services-networking/service/)

## Challenge

Scale the Deployment to two replicas, wait for both to be ready, then delete just one Pod. Does the other stay ready while the replacement starts? Two replicas on one node are not proof of node-level HA.

```bash
kubectl --context "$ctx" -n fbvideos-lab01 scale deployment/lab-web --replicas=2
kubectl --context "$ctx" -n fbvideos-lab01 rollout status deployment/lab-web --timeout=120s
kubectl --context "$ctx" -n fbvideos-lab01 get pods -l app=lab-web
```

## Troubleshooting and cleanup

- **Port already in use:** choose another local port and use it in both the port mapping or forward and the curl URL.
- **ImagePullBackOff:** use `kubectl --context "$ctx" -n fbvideos-lab01 describe pod POD_NAME`. Check the image reference and registry access from the cluster. A local Podman pull does not populate the Kubernetes node’s image store.
- Close the watch and port-forward. Remove only the container and namespace created for this lab.

```bash
podman rm fbv01-nginx
kubectl --context "$ctx" delete namespace fbvideos-lab01
```

**Validation status:** Guide and manifest reviewed; full runtime test pending.
