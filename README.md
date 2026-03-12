# vks-automation

## Overview

This repo can be used to automate VKS cluster deployment using ArgoCD.  The heart of this process is driven by the `cluster-provisioner.yaml` applicationset.  This applicationset has a generator section that determines targets for clusters to build.

### cluster-provisioner.yaml applicationset

1. Trigger

ArgoCD scans the clusters/ directory. For every subdirectory it finds that contains a file named cluster-info.json, the generator fires.

- If you have clusters/vks-cluster01/cluster-info.json, ArgoCD identifies vks-cluster01 as a candidate.

- It parses the JSON inside that file and makes those variables (like vsphere_namespace) available to the template.

2. Path Mapping

Once a cluster-info.json is found, ArgoCD calculates the basename of the path.

For the path clusters/vks-cluster01/cluster-info.json, the {{ .path.basename }} is vks-cluster01.

ArgoCD then looks at the template.spec.source.path to find the actual Kubernetes manifests:


## Install ArgoCD Supervisor Operator (if not already present)

1. [Offical Documents](https://techdocs.broadcom.com/us/en/vmware-cis/vcf/vsphere-supervisor-services-and-standalone-components/latest/using-supervisor-services/using-argo-cd-service/install-argo-cd-service.html)

2. Determine ArgoCD Version supported 
```
kubectl explain argocd.spec.version
```
3. Create vsphere namespace `argocd-shared`

4. Install ArgoCD Service

Once the ArgoCD Supervisor service is enabled, you can use the operator to install ArgoCD as a vSphere POD based deployment into the argocd-shared namespace.  Since my install in NSX segment based I can use a single shared ArgoCD install if I choise.  With  VPC networking you would need to install 1 ArgoCD instance per Org (NSX Project) most likely.  Note: In addition to installing the base ArgoCD components, this yaml also installs the `applicationset` controller needed for using an applicationset and creates a `cluster-registrar` account and rbac policy needed to register clusters.

```
apiVersion: argocd-service.vsphere.vmware.com/v1alpha1
kind: ArgoCD
metadata:
  name: argocd-shared
  namespace: argocd-shared
spec:
  version: 3.0.19+vmware.1-vks.1
  applicationSet:
    enabled: true
    replicas: 1
  localAccounts:
    - "cluster-registrar"
  rbac:
    policy: |
      p, role:cluster-manager, clusters, get, *, allow
      p, role:cluster-manager, clusters, create, *, allow
      p, role:cluster-manager, clusters, update, *, allow
      p, role:cluster-manager, clusters, delete, *, allow
      g, cluster-registrar, role:cluster-manager
```
5. Get ArgoCD Load Balancer IP
```
kubectl get svc -n argocd-shared
 NAME                               TYPE           CLUSTER-IP    EXTERNAL-IP   PORT(S)                      AGE
argocd-applicationset-controller   ClusterIP      10.96.0.204   <none>        7000/TCP                     19m
argocd-redis                       ClusterIP      10.96.0.57    <none>        6379/TCP                     19m
argocd-repo-server                 ClusterIP      10.96.0.54    <none>        8081/TCP                     19m
argocd-server                      LoadBalancer   10.96.0.78    10.0.104.4    80:32688/TCP,443:30973/TCP   19m
```
6. Get the initial admin password
```
kubectl get secret -n argocd-shared argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d
```
7. Login to UI at the External-IP or use the argocd CLI to change the password

## ArgoCD Post-Install Preparation Work

1. Clone or fork this repository into your git 

2. Verify `cluster-registrar` service account is active and roles assigned

- Check if the account is active
```
argocd login {external-ip}
argocd account list --server <your-argo-url>

NAME               ENABLED  CAPABILITIES
admin              true     login
cluster-registrar  true     apiKey, login
```
- Or check the CM directly.  Make sure the role matches the intall json.
```
kubectl get cm argocd-rbac-cm -n argocd-shared -o jsonpath='{.data.policy\.csv}'

p, role:cluster-manager, clusters, get, *, allow
p, role:cluster-manager, clusters, create, *, allow
p, role:cluster-manager, clusters, update, *, allow
p, role:cluster-manager, clusters, delete, *, allow
g, cluster-registrar, role:cluster-manager
```
3. Create Service Account and API Key for ArgoCD to automatically register cluster via the register-cluster-job.yaml

**Note**: This service account needs to be created in each vsphere-namespace you will provison clusters to.  You should securely store this token for future use.

- Generate the token
```
TOKEN=$(argocd account generate-token --account cluster-registrar)
```
- Create the secret in the Supervisor namespace where you will be creating clusters
```
kubectl create secret generic argocd-provisioner-token \
  -n test-ns \
  --from-literal=token=$TOKEN
```
4. Configure Github secret if your repository is not public.  This gets created in the namespace argocd runs.
kubectl apply -f /argocd/repo-credentials.yaml
```
apiVersion: v1
kind: Secret
metadata:
  name: secretname
  namespace: argocd-shared                         # Create secret in the namespace argocd is running
  labels:
    argocd.argoproj.io/secret-type: repository          # This is how argo finds it
stringData:
  type: git
  url: https://github.com/org/repository.git
  # GitHub App Credentials
  githubAppID: "123456"                            # Your App ID
  githubAppInstallationID: "10781393178910111217"  # Your Installation ID
  githubAppPrivateKey: |                           # The entire contents of the .pem file that you downloaded from github
    -----BEGIN RSA PRIVATE KEY-----
    {redacted}
    -----END RSA PRIVATE KEY-----
```
5. Be sure your Supervisor Cluster and namespace have been registered with your ArgoCD Instance.  You should see it in ArgoCD UI -> Settings -> Clusters.

If the Supervisor isn't listed you can register it using the argocd CLI.  You need to make sure all vSphere namespaces you are creating clusters in are also part of this registration.
```
 argocd cluster add 10.0.104.2 --namespace argocd-shared --namespace test-ns
```
6. Create Docker Container for Registration and Clenanup job from Dockerfile
```
docker build -t registry.example.com/{project}/argo-tools:v2 .
```
7. Push argo-tools image to registry
```
docker push registry.example.com/{project}/argo-tools:v2
```
8. Updated the Image in the `register-cluster-job.yaml` and `cleanup-cluster-job.yaml` and push changes to git

## Setup Repository and Create applicationset

1. Adjust the /argocd/appsets/cluster-provisioner.yaml with your correct repository details, the vsphere namespace where ArgoCD is installed and Supervisor endpoint
2. Create the applicationset
```
kubectl apply -f argocd/appsets/cluster-provisioner.yaml
```
3. Verify applicationset was created
```
kubectl get applicationset -n argocd-shared
```

## VKS Cluster LCM

I have two different examples of provisioing VKS clusters with ArgoCD.  You can choose what works best for your environment.

- **Dynamic Provisioing** (vks-cluster01 and vks-cluster02 examples): uses a centralized cluster template locate in clusters/base/cluster-class-x.y.z which can adapt as needed when cluster classes change or new variables are added for customization.
  multiple clusters can use the same cluster-class template and leverage the replacment of variables using the cluster-params.yaml and kustomization.yaml file.  This approach allows for a quick stamp out
  of many clusters with independant configs using a centralized template.

- **Static Provisioning** (vks-cluster03) uses a full cluster template in the vks-clusterXX folder.  We still use the cluster-params.yaml and kustomiaztion.yaml to replace the cluster name and set the cleanup flags, but the static
  template holds all of the cluster variables.

### Dynamic VKS Cluster Provisioning Example

This example uses a cluster-parms file, versioned cluster template and kustomization.yaml to allow for a fully automated and granular workflow.  The cluster template file can include any variables you want to define and can be used by many clusters.  The current example is somewhat minimal.  The replacment values (overwrite what is in the versioned template) are defined in the cluster-params.yaml and then replaced using the kustomization.yaml.

1. Modify one of the clusters folders in clusters-disabled/vks-cluster01 or vks-cluster02 with your desired parameters
- cluster-info.json: This file is the trigger that the applicationset looks for to launch the workflow
```
{
  "vsphere_namespace": "test-ns",          <---- Set vSphere Namespace where cluster will be created.  This is also the "trigger" the applicationset is watching for.
}
```
- cluster-params.yaml: This file provides values that kustomize will override in the cluster-class template selected.  If you don't override a parameter it will use the default from the class-template.  This is a minimal example.  To add additional variables to control you would add them to the /base/cluster-class-xxx/vks-x.x.xcc-template.yaml, the cluster-params.yaml and the kustomization.yaml replacements section.
```
apiVersion: v1
kind: ConfigMap
metadata:
  name: config-values
  namespace: test-ns     #vSphere Namespace  
data:
  CLUSTER_NAME: "vks-cluster02"
  CLEANUP_READY: "false"                        <---- This is false by default and triggers the register-cluster-job.yaml after cluster creation.
  VKS_VERSION: "v1.32.7---vmware.3-fips-vkr.1"  <---- Make sure this is compatible with whatever cluster-template and installed kubernetes service is supported on supervisor
  CP_REPLICAS: "1"
  NP1_REPLICAS: "2"
  VM_CLASS: "best-effort-large"
  STORAGE_CLASS: "vsan-default-storage-policy"
```
- kustomization.yaml: This file drives the flow of the automation as well as replacement mapping from the cluster-params file.  Replacments section reads values from cluster-parms.yaml configmap
```
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization

resources:
  - ../base/cluster-class-3.4.0
  - cluster-params.yaml

labels:
  - includeSelectors: true
    pairs:
      cert-manager: "true"
      istio: "true"

# Using replacements for the strings
replacements:
  - source:
      kind: ConfigMap
      name: config-values
      fieldPath: data.CLUSTER_NAME
    targets:
      - select: { kind: Cluster }
        fieldPaths: ["metadata.name"]
      - select: { kind: Job, name: register-cluster }
        fieldPaths: ["spec.template.spec.containers.[name=argocd-cli].env.[name=TARGET_CLUSTER_NAME].value"]
      - select: { kind: Job, name: cleanup-cluster }
        fieldPaths: ["spec.template.spec.containers.[name=argocd-cli].env.[name=TARGET_CLUSTER_NAME].value"]
# Cleanup logic from cluster-params file
  - source:
      kind: ConfigMap
      name: config-values
      fieldPath: data.CLEANUP_READY
    targets:
      - select: { kind: Job, name: register-cluster }
        fieldPaths: ["spec.template.spec.containers.[name=argocd-cli].env.[name=CLEANUP_ENABLED].value"]
      - select: { kind: Job, name: cleanup-cluster }
        fieldPaths: ["spec.template.spec.containers.[name=argocd-cli].env.[name=CLEANUP_ENABLED].value"]
  - source:
      kind: ConfigMap
      name: config-values
      fieldPath: data.VKS_VERSION
    targets:
      - select: { kind: Cluster }
        fieldPaths: ["spec.topology.version"]
  - source:
      kind: ConfigMap
      name: config-values
      fieldPath: data.VM_CLASS
    targets:
      - select: { kind: Cluster }
        fieldPaths: ["spec.topology.variables.[name=vmClass].value"]
  - source:
      kind: ConfigMap
      name: config-values
      fieldPath: data.STORAGE_CLASS
    targets:
      - select: { kind: Cluster }
        fieldPaths: ["spec.topology.variables.[name=storageClass].value"]
  - source:
      kind: ConfigMap
      name: config-values
      fieldPath: data.CP_REPLICAS
    targets:
      - select:
          kind: Cluster
        fieldPaths:
          - spec.topology.controlPlane.replicas
  - source:
      kind: ConfigMap
      name: config-values
      fieldPath: data.NP1_REPLICAS
    targets:
      - select:
          kind: Cluster
        fieldPaths:
          - spec.topology.workers.machineDeployments.0.replicas
```
2. Move the entire cluster folder (ex. vks-cluster02) from clusters-disabled/ to clusters/ folder and submit the change to your repo.
3. ArgoCD will detect change to the repo (default sync interval is 3 min).  The applicationset will create an ArgoCD Application called cluster-cluster-name.  It will then:
   - create a VKS cluster using the /clusters/base/cluster-class-x.y.z/template file and replace variabled defined in your cluster-params.yaml via replacment in the kustomization.yaml
   - register the cluster to ArgoCD using the base/common/register-cluster-job.yaml
4. Note: vks-cluster01 has an additional antrea-package.yaml which demonstrate how you could use additional supported VKS configs on a cluster build.

### Static VKS Cluster Provisioning Example

1. Reference clusters-disabled/vks-cluster03 and change vsphere_namespace as needed.
- cluster-info.json: This file is the trigger that the applicationset looks for to launch the workflow
```
{
  "vsphere_namespace": "test-ns",   <---- Set vSphere Namespace where cluster will be created.  This is also the "trigger" the applicationset is watching for.
}
```
- cluster-params.yaml: Even though we are using a static manifest and not replacing variables we still require the cluster name and cleanup ready variables in the cluster-params.yaml file because the applicationset and register/cleanup jobs require these.
```
apiVersion: v1
kind: ConfigMap
metadata:
  name: config-values
  namespace: test-ns     # vSphere Namespace  
data:
  CLUSTER_NAME: "vks-cluster03"
  CLEANUP_READY: "false"      <---- This is false by default and triggers the register-cluster-job.yaml after cluster 
```
- kustomization.yaml: This file drives the flow of the automation as well as replacement mapping from the cluster-params file.  Even thought we are using a static manifest we still need this to drive flow and execute replacements for clustername and jobs.
```
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization

resources:
  - vks-cluster03-manifest.yaml
  - cluster-params.yaml
  - ../base/common/

replacements:
  - source:
      kind: ConfigMap
      name: config-values
      fieldPath: data.CLUSTER_NAME
    targets:
      - select: { kind: Cluster }
        fieldPaths: ["metadata.name"]
      - select: { kind: Job, name: register-cluster }
        fieldPaths: ["spec.template.spec.containers.[name=argocd-cli].env.[name=TARGET_CLUSTER_NAME].value"]
      - select: { kind: Job, name: cleanup-cluster }
        fieldPaths: ["spec.template.spec.containers.[name=argocd-cli].env.[name=TARGET_CLUSTER_NAME].value"]
# Cleanup logic from cluster-params file
  - source:
      kind: ConfigMap
      name: config-values
      fieldPath: data.CLEANUP_READY
    targets:
      - select: { kind: Job, name: register-cluster }
        fieldPaths: ["spec.template.spec.containers.[name=argocd-cli].env.[name=CLEANUP_ENABLED].value"]
      - select: { kind: Job, name: cleanup-cluster }
        fieldPaths: ["spec.template.spec.containers.[name=argocd-cli].env.[name=CLEANUP_ENABLED].value"]
```
2. Move the entire cluster folder (ex. vks-cluster03) from clusters-disabled/ to clusters/ folder and submit the change to your repo.
3. ArgoCD will detect change to the repo (default sync interval is 3 min).  The applicationset will create an ArgoCD Application called cluster-cluster-name.  It will then:
   - create a VKS cluster using the /clusters/clustername/vks-cluster03-manifest.yaml defined in the kustomization
   - register the cluster to ArgoCD using the base/common/register-cluster-job.yaml

### Updating Cluster

1. For dynamic clusters change parameters in cluster-params.yaml.  For static cluster change the static cluster manifest.
2. Submit change to git repository
3. ArgoCD will detect the change and remmediate the cluster
4. This can change items like version, vm size, scale nodes, etc

### Deleting Cluster

Deleting a cluster is a two stage process if you want to assure the cluster is gracefully removed from ArgoCD -> Settings -> Clusters.

1. Change the cluster-params.yaml `CLEANUP_READY` field to true and push change to git.  This triggers the cluster-cleanup-job to run which removes the cluster from ArgoCD
2. Once the clusteer is removed from ArgoCD Settings -> Clusters, you can move the entire vks-clusterXX folder from /cluster to /clusters-disabled and push the change to git.
3. Once the change is synced the cluster will begin deletion process
4. The deletion process can take some time to complete due to the way cluster API processes this.  The CP node(s) are deleted first and then the worker nodes wait for the node drain timeout before they get deleted.

## Troubleshooting

- Cluster not provisioning and error in the argocd-applicationset controller similar to
```
level=error msg="validation error found during application validation: application destination spec is invalid: error getting cluster by server \"https://{supervisorIP}:443\": rpc error: code = NotFound desc = cluster \"https://{supervisorIP}443\" not found" applicationset=argocd-shared/cluster-provisioner
time="2026-03-10T16:48:04Z" level=info msg="end reconcile in 118.551923ms" applicationset=argocd-shared/cluster-provisioner requeueAfter=3m0s
```
Cause: Supervisor has not been added to argoCD or the vsphere namespace is not part of the Supervisor control
Fix: Register Supervisor and include all vsphere namespace you intent to provision clusters from ArgoCD to
```
 argocd cluster add 10.0.104.2 --namespace argocd-shared --namespace test-ns
```

- cluster showing as unknown in ArgoCD UI and CLI
Fix: This is a known issue until an argoCD application has been deployed to the cluster

- Verify argo-manager SA and secret are created on the workload cluster.  You can verify this works by doing
```
kubectl auth can-i list nodes --as=system:serviceaccount:kube-system:argocd-manager
```

- Verify cluster secret is properly formated in the ns where argo is running
```
kubectl get secret cluster-10.0.104.5-2784474006 -n argocd-shared -o jsonpath='{.data.config}' | base64 -d
```
You will see base64 encoded "certData":"b64certdata","keyData":"b64keydata","caData":"b64cadata". this should be like you see in the kubeconfig

- Check if the accounts still exist
```
kubectl get cm argocd-cm -n argocd-shared -o jsonpath='{.data}' | grep -oE "accounts\.[^:]+"
```
- Check if a specific account (e.g., 'admin') is disabled or has specific flags
```
kubectl get cm argocd-cm -n argocd-shared -o jsonpath='{.data.accounts\.admin}'
```
- Extract only the RBAC policy CSV
```
kubectl get cm argocd-rbac-cm -n argocd-shared -o jsonpath='{.data.policy\.csv}'
```

- Grep for cluster-specific permissions to see who can add/manage them
```
kubectl get cm argocd-rbac-cm -n argocd-shared -o jsonpath='{.data.policy\.csv}' | grep "clusters,"
```

Also run `argocd account list` to verify the one used in job is there

- View Cluster Secret
```
# Check the server URL and the name assigned to the cluster
kubectl get secret -n argocd-shared -l argocd.argoproj.io/secret-type=cluster -o jsonpath='{range .items[*]}{.metadata.name}{"\t"}{.data.server}{"\n"}{end}' | while read name server; do echo -en "$name\t"; echo "$server" | base64 -d; echo; done

# Verify if the config uses 'bearerToken' or 'tlsClientConfig' (Certs)
kubectl get secret cluster-10.0.104.5 -n argocd-shared -o jsonpath='{.data.config}' | base64 -d | grep -oE "(bearerToken|tlsClientConfig)"
```

- Get workload cluster secret
```
kubectl get secret -n kube-system $(kubectl get sa argocd-manager -n kube-system -o jsonpath='{.secrets[0].name}') -o jsonpath='{.data.token}' | base64 -d | cut -c 1-20
```