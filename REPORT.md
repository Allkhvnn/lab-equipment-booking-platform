# Lab Equipment Booking Platform: Cloud Final Project

**Student:** Alikhan Taimas | **Prefix:** `ci-alikhan-taimas-9316` | **Cloud:** AWS us-east-1
**Theme:** Lab equipment booking | **Load profile:** spiky

## 1. Variant parameters
| Parameter | Value |
|---|---|
| Resource prefix | ci-alikhan-taimas-9316 |
| VPC CIDR | 10.37.0.0/16 |
| Public subnets | 10.37.0.0/24, 10.37.1.0/24 |
| App subnets | 10.37.10.0/24, 10.37.11.0/24 |
| DB subnets | 10.37.20.0/24, 10.37.21.0/24 |
| Kubernetes | Amazon EKS 1.35, 2 nodes in 2 AZs (autoscaling group 2 to 4) |
| Database | PostgreSQL primary (us-east-1a) + streaming replica (us-east-1b) on EC2, not RDS |
| Analytics | ClickHouse on EC2 |
| Scaling | HPA 70% CPU, min 2, max 8 pods |

## 2. Architecture
Internet -> AWS Load Balancer (public subnets) -> EKS pods in app subnets (2 AZs) -> PostgreSQL primary/replica and ClickHouse in private DB subnets. Private subnets reach the internet through one NAT gateway. DB password lives in AWS Secrets Manager. Backups go to S3 every hour.

## 3. M1: Local run
![evidence/m1-healthz.png](evidence/m1-healthz.png)
![evidence/m1-readyz.png](evidence/m1-readyz.png)
![evidence/m1-docs.png](evidence/m1-docs.png)

## 4. M2: Account security and cost control
Root has MFA and no access keys. Daily work uses IAM user `ci-alikhan-taimas-9316-admin`. Budget of 40 USD with alerts at 50%, 80% and 100% (forecast).
![evidence/m2-mfa.png](evidence/m2-mfa.png)
![evidence/m2-budgets.png](evidence/m2-budgets.png)
![evidence/m2-identity.png](evidence/m2-identity.png)

## 5. M3 to M5: Terraform, network, security
All infrastructure is code in `infra/terraform`. State is in S3 with versioning, encryption and native lock file. DB security group allows port 5432 only from app subnets. VMs have no SSH and no public IP, access is through AWS Systems Manager Session Manager.
![evidence/m3-tf-init.png](evidence/m3-tf-init.png)
![evidence/m4-network-plan.png](evidence/m4-network-plan.png)
![evidence/m5-plan.png](evidence/m5-plan.png)

## 6. M6: Database
PostgreSQL streaming replication from zone a to zone b. Hourly `pg_dump` to S3 via cron, backups expire after 7 days (lifecycle rule).
![evidence/m6-instances.png](evidence/m6-instances.png)
![evidence/m6-replication.png](evidence/m6-replication.png)
![evidence/m6-replica.png](evidence/m6-replica.png)
![evidence/m6-backup.png](evidence/m6-backup.png)
![evidence/m6-clickhouse.png](evidence/m6-clickhouse.png)

## 7. M7: Kubernetes, load balancer, autoscaling
Image in ECR with scan on push. Pods are spread across zones, have readiness (/readyz) and liveness (/healthz) probes and CPU/memory limits.
![evidence/m7-nodes.png](evidence/m7-nodes.png)
![evidence/m7-pods.png](evidence/m7-pods.png)
![evidence/m7-lb-docs.png](evidence/m7-lb-docs.png)
![evidence/m7-hpa.png](evidence/m7-hpa.png)

**Spike test:** 20 load generators started at once. CPU went to 469% of target, HPA scaled pods from 2 to 4+ within about a minute, then back to 2 after the load stopped.
![evidence/m7-hpa-spike.png](evidence/m7-hpa-spike.png)

## 8. M8: CI/CD
GitHub Actions `ci-cd.yaml`: on every push to main it runs syntax check, pytest and `terraform validate`, then builds the image, pushes it to ECR with the commit SHA tag and rolls it out to EKS.
![evidence/m8-actions.png](evidence/m8-actions.png)

## 9. M9: Drills
| Drill | Result |
|---|---|
| Zone failure (drain node in us-east-1a) | All pods moved to us-east-1b, site kept answering 200, 0 s downtime |
| Restore from S3 backup | Latest dump restored into a new database in about 2 minutes (RTO ~2 min, RPO 1 h) |
| HPA spike | 2 to 4+ pods automatically |
![evidence/m9-zone-drain-1.png](evidence/m9-zone-drain-1.png)
![evidence/m9-zone-drain-2.png](evidence/m9-zone-drain-2.png)
![evidence/m9-restore.png](evidence/m9-restore.png)

## 10. Problems and decisions
- **Free Tier instance types:** `t3.medium` nodes failed with "not eligible for Free Tier". Switched to `c7i-flex.large`. ![evidence/m7-freetier-issue.png](evidence/m7-freetier-issue.png)
- **One NAT gateway instead of two:** halves the cost; trade-off is that private subnets lose internet if zone a fails (pods and DB keep working).
- **Access keys for GitHub Actions:** simple for the project; OIDC role would be better in production.
- **Uploads use local pod storage:** next step is S3 storage with IAM role for pods.

## 11. Cost
Whole platform costs about 0.35 USD per hour (EKS 0.10, nodes, 3 DB VMs, NAT, load balancer). It is created with `terraform apply` only for work and removed with `terraform destroy` after.
