# AWS EC2 Image Builder Golden AMI Factory (AL2023: General, CIS Level 1, CIS Level 2)

One-command **Amazon Linux 2023** Golden AMI pipeline built with **AWS EC2 Image Builder**, **AWS CloudFormation**, **Amazon S3**, **OpenSCAP**, and **Trivy / Amazon Inspector**.

Use `./golden-ami.sh` with `--general`, `--cis1`, or `--cis2` to deploy the CloudFormation stacks, build & harden the AMI, reboot and run compliance + vulnerability scans, and publish the verified AMI ID (and optionally update an SSM Parameter for Auto Scaling Group patching).

```text
./golden-ami.sh --cis1 --bucket <bucket> --wait
   │
   ├─► Build Phase       : Update AL2023 -> Apply general / cis1 / cis2 (+ optional web server) -> Reboot
   ├─► Validate Phase    : Verify sshd, SSM, auditd, chrony -> Post-reboot OpenSCAP audit -> Upload reports to S3
   ├─► Snapshot          : Create candidate AMI
   ├─► Test & CVE Gate   : Boot separate test EC2 -> Verify services -> Run Trivy CVE scan (+ optional Inspector)
   └─► Publish           : Distribute Golden AMI (cross-account optional) -> Print AMI ID -> Update SSM Parameter
```

---

## Hardening Profiles

| Flag | Profile (`HardeningProfile`) | What It Enforces | Best For |
| :--- | :--- | :--- | :--- |
| **`--general`** | `general` | SSH hardening (`sshd_config.d`), kernel/network `sysctl` hardening, `auditd` + `chronyd`, SSM verification | Everyday workloads needing a clean, low-friction hardened baseline |
| **`--cis1`** | `cis-level1` | `general` + OpenSCAP **CIS AL2023 Level 1 Server** (`xccdf_org.ssgproject.content_profile_cis_server_l1`) remediation + post-reboot audit | Production workloads balancing security benchmarks with broad app compatibility |
| **`--cis2`** | `cis-level2` | `general` + OpenSCAP **CIS AL2023 Level 2 Server** (`xccdf_org.ssgproject.content_profile_cis`) remediation + unused kernel module blacklisting + core-dump restrictions + post-reboot audit | Regulated / high-security environments (PCI-DSS, HIPAA, strict compliance) |

---

## Vulnerability Scanning: Trivy Gate + Native Amazon Inspector

AWS has its own native vulnerability scanning service (**Amazon Inspector**), and EC2 Image Builder integrates with both approaches:

1. **Pre-Publish CVE Gate via Trivy (Enabled by default, \$0 extra AWS cost):**
   During the Image Builder `test` phase, [vuln-scan.sh](scripts/hardening/vuln-scan.sh) runs on a separate test EC2 instance booted from the candidate AMI, uploads JSON/table CVE reports to S3 (when `--logs-bucket` is provided), and **blocks publishing** if fixable CVEs match `--fail-on-cve` (default: `CRITICAL`; supports `NONE`, `CRITICAL`, or `HIGH,CRITICAL`). Because it runs on the test instance after the candidate snapshot is captured, zero scanner binaries remain in your published Golden AMI.
2. **AWS Native Amazon Inspector (`--inspector`):**
   Passing `--inspector` sets `ImageScanningConfiguration.ImageScanningEnabled: true` on `AWS::ImageBuilder::ImagePipeline`, enabling native AWS Inspector scanning (requires Amazon Inspector EC2 scanning enabled in your AWS account; standard Inspector pricing applies after AWS's trial window).

---

## Quick Start (`./golden-ami.sh`)

```bash
chmod +x golden-ami.sh upload-to-s3.sh scripts/*.sh scripts/hardening/*.sh

# 1. General hardened AL2023 AMI (auto-detects default VPC/subnet, builds & waits for AMI ID)
./golden-ami.sh --general --bucket <your-scripts-bucket> --wait

# 2. CIS Level 1 AL2023 AMI with compliance & CVE reports saved to S3
./golden-ami.sh --cis1 --bucket <your-scripts-bucket> --logs-bucket <your-logs-bucket> --wait

# 3. CIS Level 2 AL2023 AMI with Inspector enabled, HIGH/CRITICAL CVE gate, and SSM parameter output
./golden-ami.sh \
  --cis2 \
  --bucket <your-scripts-bucket> \
  --logs-bucket <your-logs-bucket> \
  --inspector \
  --fail-on-cve HIGH,CRITICAL \
  --ssm-param /golden-ami/al2023/cis2/latest \
  --wait
```

Run `./golden-ami.sh --help` for all flags (`--vpc`, `--subnet`, `--region`, `--arch arm64`, `--web apache|nginx`, `--target-account`, `--version`, `--debug-on-fail`).

---

## Repository Structure

```text
aws-image-builder/
├── golden-ami.sh                            # Single CLI entrypoint (--general | --cis1 | --cis2)
├── upload-to-s3.sh                          # Uploads ./scripts to your S3 scripts bucket
├── scripts/
│   ├── main.sh                              # Entrypoint (routes profile + optional apps)
│   ├── hardening/
│   │   ├── general.sh                       # SSH, sysctl, auditd, chrony, SSM baseline
│   │   ├── cis-level1.sh                    # OpenSCAP CIS Level 1 Server remediation
│   │   ├── cis-level2.sh                    # OpenSCAP CIS Level 2 Server + kernel/module hardening
│   │   ├── verify-compliance.sh             # Post-reboot validation, OpenSCAP audit & S3 upload
│   │   └── vuln-scan.sh                     # Test-phase Trivy CVE gate & S3 report upload
│   ├── install-apache.sh                    # Optional Apache HTTP Server
│   ├── install-nginx.sh                     # Optional Nginx
│   └── install-postgres.sh                  # Optional PostgreSQL
└── cloudformation/
    ├── iam.yml                              # Instance profile (SSM + scoped S3) & lifecycle role
    ├── security-group.yml                   # Egress-only SG (no inbound SSH port 22 needed)
    └── builder.yml                          # Infra, component (with Reboot + CVE gate), recipe, pipeline, lifecycle
```

---

## Important Notes & Caveats

- **Immutability on updates:** EC2 Image Builder Components and Recipes are immutable per semantic version. If you modify `cloudformation/builder.yml` (the component or recipe definition), bump `--version 1.0.1`. If you only modify scripts under `scripts/`, `./golden-ami.sh` uploads the updated scripts to S3 so you don't need to bump `--version`.
- **Single-volume CIS partitioning rules:** CIS benchmarks check for separate mount partitions (`/tmp`, `/var`, `/var/log`, `/var/log/audit`, `/home`). Single-volume AMIs cannot auto-remediate partition layouts via `oscap --remediate`, so the OpenSCAP runner treats exit code `2` (remaining/non-applicable rules) as non-fatal while failing on exit code `1` (scanner error).
- **Cross-account encrypted AMIs:** `builder.yml` defaults `EncryptRootVolume=true` using the account's default EBS encryption key. If passing `--target-account`, either override `EncryptRootVolume=false` in CloudFormation or configure a shared Customer Managed KMS Key (`KmsKeyId`), since default `aws/ebs` snapshots cannot be shared cross-account.
- **Debugging failed builds:** Pass `--debug-on-fail` (`TerminateInstanceOnFailure=false`) so Image Builder keeps failed temporary instances running for inspection via **AWS SSM Session Manager**.
