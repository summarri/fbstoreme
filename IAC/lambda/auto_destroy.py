"""
Lambda: auto_destroy
Triggered by: SNS topic (budget_breach) when AWS Budget hits $45.
Action:
  1. Scale EKS node group to 0 (stops EC2 billing immediately)
  2. Stop RDS instance (stops RDS billing immediately)
  3. Send alert email with what was done and next manual steps
  4. Does NOT delete infrastructure — just stops the meters.
     Full teardown requires: terraform destroy (manual)

Why not full delete?
  - Terraform state is the source of truth. Deleting resources outside
    Terraform creates state drift that is painful to recover from.
  - Stopping resources is reversible. Deletion is not.
  - EKS cluster deletion takes 10+ minutes and can fail silently in Lambda.
"""

import os
import boto3
import logging
import json

logger = logging.getLogger()
logger.setLevel(logging.INFO)

CLUSTER_NAME    = os.environ["EKS_CLUSTER_NAME"]
NODE_GROUP_NAME = os.environ["EKS_NODE_GROUP_NAME"]
DB_IDENTIFIER   = os.environ["RDS_IDENTIFIER"]
SNS_TOPIC_ARN   = os.environ["SNS_TOPIC_ARN"]

eks = boto3.client("eks")
rds = boto3.client("rds")
sns = boto3.client("sns")


def scale_eks_to_zero():
    response = eks.update_nodegroup_config(
        clusterName=CLUSTER_NAME,
        nodegroupName=NODE_GROUP_NAME,
        scalingConfig={"desiredSize": 0, "minSize": 0, "maxSize": 1},
    )
    logger.info("EKS scaled to 0: %s", response["update"]["id"])
    return "scaled to 0"


def stop_rds():
    response = rds.describe_db_instances(DBInstanceIdentifier=DB_IDENTIFIER)
    status = response["DBInstances"][0]["DBInstanceStatus"]

    if status == "available":
        rds.stop_db_instance(DBInstanceIdentifier=DB_IDENTIFIER)
        logger.info("RDS stopped.")
        return "stopped"
    else:
        logger.info("RDS already in state: %s", status)
        return status


def notify(subject: str, message: str):
    sns.publish(
        TopicArn=SNS_TOPIC_ARN,
        Subject=subject,
        Message=message,
    )


def handler(event, context):
    logger.info("AUTO-DESTROY triggered by budget breach. Event: %s", json.dumps(event))
    results = {}

    # Parse SNS message to get budget details
    budget_message = "Budget threshold reached"
    try:
        sns_message = json.loads(event["Records"][0]["Sns"]["Message"])
        budget_message = (
            f"Budget: {sns_message.get('budgetName', 'unknown')}\n"
            f"Actual spend: ${sns_message.get('actualSpend', {}).get('amount', 'unknown')}\n"
            f"Limit: ${sns_message.get('budgetLimit', {}).get('amount', 'unknown')}\n"
        )
    except Exception:
        pass

    try:
        results["eks"] = scale_eks_to_zero()
    except Exception as e:
        logger.error("Failed to scale EKS: %s", e)
        results["eks"] = f"ERROR: {e}"

    try:
        results["rds"] = stop_rds()
    except Exception as e:
        logger.error("Failed to stop RDS: %s", e)
        results["rds"] = f"ERROR: {e}"

    alert_message = (
        f"⚠️  BUDGET BREACH — Auto-destroy triggered\n\n"
        f"{budget_message}\n"
        f"Actions taken:\n"
        f"  EKS node group → {results.get('eks')}\n"
        f"  RDS {DB_IDENTIFIER} → {results.get('rds')}\n\n"
        f"Hourly EC2 and RDS billing has been stopped.\n\n"
        f"Remaining charges (still running 24/7):\n"
        f"  - EKS control plane: ~$0.10/hr\n"
        f"  - S3, EBS, Secrets, KMS: flat storage fees\n\n"
        f"To fully stop ALL charges:\n"
        f"  cd IAC && terraform destroy\n\n"
        f"To restart the app:\n"
        f"  Invoke Lambda: {CLUSTER_NAME}-auto-on\n"
    )

    logger.warning(alert_message)
    notify("⚠️ [StoreMe] BUDGET BREACH — Resources stopped", alert_message)

    return {"statusCode": 200, "body": results}
