# JupyterHub Exam

Terraform that provisions a JupyterHub exam environment for one course on an
existing EKS cluster (`jupyter-open-prd`): the JupyterHub Helm release with
LTI 1.1 login from Canvas, the exam API (snapshots), their ACM certificates and
DNS names:

- Exam: `https://exam-test100-exam.open.jupyter.ubc.ca/jupyter`
- Exam API: `https://exam-test100-api.open.jupyter.ubc.ca`

Student work is stored on the prd exam EFS (`efs_handle`,
`fs-06372f3072d6ed0f2`) under `exam-test100/<username>`.

The examples below use the course TEST 100: `exam_name` = `exam-test100`
(always `exam-<course>`), files and workspace named `test100`.

## 1. Collect requirements from the instructors

- Course name and Canvas course URL
- Exam dates and times
- Expected number of students
- Packages and libraries the exam needs
- Exam papers

## 2. Build the exam image

Each course has its own image repo, `https://github.com/ubc/jupyterhub-exam-test100`.
A GitHub Action creates the ECR repository, so there is nothing to create by hand.

1. Prepare the repo for the new course and add the instructors' GitHub accounts.
2. Update the `Dockerfile` with the packages and libraries. A `git push` builds
   the image and pushes it to ECR.
3. Instructors upload the exam papers to the same repo; each push builds and
   pushes a new image.
4. Confirm the image in ECR (`jupyterhub-exam-test100`) and note the tag of the
   final build (`sha-xxxxxxx`): that's `exam_image_tag`.

## 3. Create the exam's secrets in Vault

Each exam has three secrets. They live in Vault (KV v2), never in the tfvars,
one path per exam: `secret/jupyter/prod/exam-test100`. Terraform finds them
through `vault_mount` and `vault_secret_path` in the tfvars (step 4), so use
the same path in both places.

| Key | Length | Used as |
|---|---|---|
| `proxy_secret_token` | 36 | `proxy.secretToken` |
| `lti_secret` | 16 | LTI 1.1 shared secret; also goes into the Canvas app (step 6) |
| `exam_api_key` | 26 | `examapi.apiKey`; sent to instructors for snapshots (step 7) |

Generate them straight into Vault (the values never appear on screen or in the
shell history):

```bash
export VAULT_ADDR=...   # your Vault address
export VAULT_TOKEN="xx"   # your Vault token (or run: vault login)

gen() { openssl rand -base64 48 | tr -dc 'A-Za-z0-9' | head -c "$1"; }
vault kv put secret/jupyter/prod/exam-test100 \
  proxy_secret_token="$(gen 36)" \
  lti_secret="$(gen 16)" \
  exam_api_key="$(gen 26)"
```

`vault kv put` replaces every key at the path. To add or change one key and keep
the others, use `vault kv patch` instead. Check the keys (names only):

```bash
vault kv get -format=json secret/jupyter/prod/exam-test100 | jq '.data.data | keys'
```

If an exam is provisioned again later and Canvas already has its LTI app, keep
the existing secrets: a new `lti_secret` breaks the Canvas link until the app
is updated.

## 4. Prepare the course's tfvars

The tfvars live in jhub-config, one file per course in `exams/` (no per-course
folder): `exams/test100.tfvars`.

```bash
git clone https://repo.code.ubc.ca/devops/jhub-config.git
vi jhub-config/exams/test100.tfvars
```

```hcl
eks_cluster_name  = "jupyter-open-prd"
exam_namespace    = "exam-test100"
exam_name         = "exam-test100"
route53_zone_name = "open.jupyter.ubc.ca"
exam_image        = "<account-id>.dkr.ecr.ca-central-1.amazonaws.com/jupyterhub-exam-test100"
exam_image_tag    = "sha-xxxxxxx"   # from step 2
efs_handle        = "fs-06372f3072d6ed0f2"   # prd exam EFS: the ID, not the DNS name
vault_mount       = "secret"                      # Vault path = <vault_mount>/<vault_secret_path>
vault_secret_path = "jupyter/prod/exam-test100"   # = secret/jupyter/prod/exam-test100 (step 3)
```

The three tokens (`proxy_secret_token`, `lti_secret`, `exam_api_key`) are
not in this file: Terraform reads them from Vault, at
`<vault_mount>/<vault_secret_path>`.

**The two must match where the tokens were created in step 3.** If they
don't, `terraform plan` fails reading the secret (no secret at that path, or
a missing key). Either fix `vault_mount`/`vault_secret_path` in the tfvars to
point at where the tokens are, or move the tokens to the expected path:
create them there (step 3, or copy the values) and delete the wrong one with
`vault kv metadata delete <wrong path>`. If an exam environment already runs
with those tokens, copy the values rather than generating new ones.

## 5. Provision the exam environment

Provision a test exam environment first and check it end to end (login from
Canvas, the image, the files), then the real one.

```bash
saml2aws login
kubectl config use-context arn:aws:eks:ca-central-1:<account-id>:cluster/jupyter-open-prd
export VAULT_ADDR=...   # Terraform reads the secrets with your Vault token
export VAULT_TOKEN="xx"   # your Vault token (or run: vault login)

git clone https://github.com/ubc/jupyterhub-exam.git
cd jupyterhub-exam
terraform init
terraform workspace new test100      # first time for this course
terraform workspace select test100   # afterwards
terraform apply --var-file test100.tfvars   # path to your copy of the file
```

State is local, one workspace per course (`terraform.tfstate.d/test100/`).
It contains the secrets read from Vault, so keep it private.

Check the hub and exam API pods:

```bash
kubectl get pods -n exam-test100
```

## 6. Create the exam link in Canvas

Create the exam link in the Canvas sandbox first (see
[Canvas LTI setup](https://confluence.it.ubc.ca/spaces/LTHub/pages/475380510/JupyterHub+Exam+-+Provisioning+and+Runbook#JupyterHubExamProvisioningandRunbook-CanvasLTIsetup)
in Confluence), with:

- Consumer key: `exam-test100`
- Shared secret: `vault kv get -field=lti_secret secret/jupyter/prod/exam-test100`
- Launch URL: `https://exam-test100-exam.open.jupyter.ubc.ca/jupyter/hub/lti/launch`

## 7. Send the exam details to the instructors

Email the instructors the final exam information, including how to collect the
students' work with the exam API. Send the API key
(`terraform output -raw exam_api_key`) over a secure channel, not in the email
body.

Collecting the work takes two calls: the first takes a snapshot of every
student's folder, the second downloads it as one zip.

1. Take a snapshot. Give it a name; the response returns the snapshot's full
   name, which is that name plus the date:
   ```bash
   curl --location --request POST 'https://exam-test100-api.open.jupyter.ubc.ca/snapshot_all' \
     --header 'X-Api-Key: <exam_api_key>' \
     --form 'SNAPSHOT_NAME="test100-snapshot"'
   ```
   For example, `test100-snapshot` comes back as `test100-snapshot_2026-12-05`.
2. Download it, with the full name from step 1:
   ```bash
   curl --location --request POST 'https://exam-test100-api.open.jupyter.ubc.ca/get_snapshot_zip' \
     --header 'X-Api-Key: <exam_api_key>' \
     --header 'Content-Type: application/x-www-form-urlencoded' \
     --data-urlencode 'SNAPSHOT_NAME=test100-snapshot_2026-12-05' \
     --output students.zip
   ```

Use a new name for each snapshot (e.g. `test100-snapshot_2`) when taking more
than one.

## Access students' exam folders

Student folders are on the exam EFS (`fs-06372f3072d6ed0f2`) under `exam-test100/<username>`.
To read them, mount the EFS on the sysadmin jumpbox.

1. Get a mount target IP of the exam EFS (EFS DNS names don't resolve across
   the jumpbox peering, so mount by IP):
   ```bash
   aws efs describe-mount-targets --region ca-central-1 --file-system-id fs-06372f3072d6ed0f2 \
     --query 'MountTargets[].[AvailabilityZoneName,IpAddress]' --output table
   ```
2. On the jumpbox:
   ```bash
   sudo mkdir -p /mnt/exam
   sudo mount -t nfs4 -o nfsvers=4.1,rsize=1048576,wsize=1048576,hard,timeo=600,retrans=2 \
     <mount-target-ip>:/ /mnt/exam/
   sudo ls /mnt/exam/exam-test100/              # one folder per student
   sudo ls -la /mnt/exam/exam-test100/<username>/
   ```
   The folders are owned by root (the exam servers run as uid 0), hence `sudo`.
   If the mount hangs, NFS from the jumpbox isn't open to that EFS's mount
   targets (routes and security group rules; see jumpbox access in
   aws-eks-terraform).
3. Unmount when done, before jumpbox access is switched off (or the mount hangs):
   ```bash
   sudo umount /mnt/exam
   ```

## Clean up

Once the exam is over and the instructors have what they need:

```bash
terraform workspace select test100
terraform destroy --var-file test100.tfvars   # path to your copy of the file
```

Then delete the exam's secrets: `vault kv metadata delete secret/jupyter/prod/exam-test100`.
