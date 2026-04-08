"""
Lambda: auto_on
Triggered by: EventBridge Scheduler (daily) OR manual invocation from AWS Console.
Action: Start RDS instance and scale EKS node group to 1.

Note: RDS takes ~2-3 minutes to become available after start.
      EKS node takes ~2-3 minutes to join the cluster after EC2 boots.
      Allow ~5 minutes after triggering before the app is reachable.
"""

import os
import boto3
import logging
import time

logger = logging.getLogger()
logger.setLevel(logging.INFO)

CLUSTER_NAME    = os.environ["EKS_CLUSTER_NAME"]
NODE_GROUP_NAME = os.environ["EKS_NODE_GROUP_NAME"]
DB_IDENTIFIER   = os.environ["RDS_IDENTIFIER"]
SNS_TOPIC_ARN   = os.environ["SNS_TOPIC_ARN"]

eks = boto3.client("eks")
rds = boto3.client("rds")
sns = boto3.client("sns")


def start_rds():
    """Start RDS instance if it is currently stopped."""
    response = rds.describe_db_instances(DBInstanceIdentifier=DB_IDENTIFIER)
    status = response["DBInstances"][0]["DBInstanceStatus"]

    if status == "stopped":
        rds.start_db_instance(DBInstanceIdentifier=DB_IDENTIFIER)
        logger.info("RDS %s start initiated.", DB_IDENTIFIER)
        return "starting"
    elif status == "available":
        logger.info("RDS %s is already running.", DB_IDENTIFIER)
        return "already_running"
    else:
        logger.info("RDS %s is in state: %s — skipping.", DB_IDENTIFIER, status)
        return status


def scale_eks_to_one():
    """Scale EKS node group desired count to 1."""
    response = eks.update_nodegroup_config(
        clusterName=CLUSTER_NAME,
        nodegroupName=NODE_GROUP_NAME,
        scalingConfig={
            "desiredSize": 1,
            "minSize": 0,
            "maxSize": 1,
        },
    )
    logger.info("EKS node group scaling to 1: %s", response["update"]["id"])
    return response


def notify(message: str):
    sns.publish(
        TopicArn=SNS_TOPIC_ARN,
        Subject="[StoreMe] Auto-On Complete",
        Message=message,
    )


def handler(event, context):
    logger.info("Auto-on triggered. Event: %s", event)
    results = {}

    try:
        results["rds"] = start_rds()
    except Exception as e:
        logger.error("Failed to start RDS: %s", e)
        results["rds"] = f"ERROR: {e}"

    try:
        scale_eks_to_one()
        results["eks"] = "scaling to 1"
    except Exception as e:
        logger.error("Failed to scale EKS: %s", e)
        results["eks"] = f"ERROR: {e}"

    message = (
        f"Auto-on triggered.\n"
        f"RDS {DB_IDENTIFIER}: {results.get('rds')}\n"
        f"EKS node group: {results.get('eks')}\n"
        f"Allow ~5 minutes for everything to be ready.\n"
    )
    logger.info(message)
    notify(message)

    return {"statusCode": 200, "body": results}
