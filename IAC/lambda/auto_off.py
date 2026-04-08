"""
Lambda: auto_off
Triggered by: EventBridge Scheduler at 12:00 AM PH time (16:00 UTC) daily.
Action: Scale EKS node group to 0 and stop RDS instance.
"""

import os
import boto3
import logging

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
    """Scale EKS node group desired count to 0."""
    response = eks.update_nodegroup_config(
        clusterName=CLUSTER_NAME,
        nodegroupName=NODE_GROUP_NAME,
        scalingConfig={
            "desiredSize": 0,
            "minSize": 0,
            "maxSize": 1,
        },
    )
    logger.info("EKS node group scaling to 0: %s", response["update"]["id"])
    return response


def stop_rds():
    """Stop RDS instance if it is currently available."""
    response = rds.describe_db_instances(DBInstanceIdentifier=DB_IDENTIFIER)
    status = response["DBInstances"][0]["DBInstanceStatus"]

    if status == "available":
        rds.stop_db_instance(DBInstanceIdentifier=DB_IDENTIFIER)
        logger.info("RDS %s stop initiated.", DB_IDENTIFIER)
        return "stopped"
    else:
        logger.info("RDS %s is already in state: %s — skipping.", DB_IDENTIFIER, status)
        return status


def notify(message: str):
    sns.publish(
        TopicArn=SNS_TOPIC_ARN,
        Subject="[StoreMe] Auto-Off Complete",
        Message=message,
    )


def handler(event, context):
    logger.info("Auto-off triggered. Event: %s", event)
    results = {}

    try:
        scale_eks_to_zero()
        results["eks"] = "scaled to 0"
    except Exception as e:
        logger.error("Failed to scale EKS: %s", e)
        results["eks"] = f"ERROR: {e}"

    try:
        results["rds"] = stop_rds()
    except Exception as e:
        logger.error("Failed to stop RDS: %s", e)
        results["rds"] = f"ERROR: {e}"

    message = (
        f"Auto-off completed at 12:00 AM PH time.\n"
        f"EKS node group: {results.get('eks')}\n"
        f"RDS {DB_IDENTIFIER}: {results.get('rds')}\n"
    )
    logger.info(message)
    notify(message)

    return {"statusCode": 200, "body": results}
