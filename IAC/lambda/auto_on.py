"""
Lambda: auto_on
Triggered by: Manual invocation from AWS Console.
Action: Start the EC2 instance (or resume from hibernate).

Note: If instance was hibernated: resumes in ~25 seconds (memory restored).
      If instance was cold-stopped: boots in ~90 seconds (full OS + k3s start).
      start_instances works the same way for both; AWS handles the distinction.
"""

import os
import boto3
import logging

logger = logging.getLogger()
logger.setLevel(logging.INFO)

INSTANCE_ID   = os.environ["EC2_INSTANCE_ID"]
SNS_TOPIC_ARN = os.environ["SNS_TOPIC_ARN"]

ec2 = boto3.client("ec2")
sns = boto3.client("sns")


def start_instance():
    response = ec2.describe_instances(InstanceIds=[INSTANCE_ID])
    state = response["Reservations"][0]["Instances"][0]["State"]["Name"]

    if state == "stopped":
        ec2.start_instances(InstanceIds=[INSTANCE_ID])
        logger.info("EC2 %s start initiated.", INSTANCE_ID)
        return "starting"
    elif state == "running":
        logger.info("EC2 %s is already running.", INSTANCE_ID)
        return "already_running"
    else:
        logger.info("EC2 %s is in state: %s — skipping.", INSTANCE_ID, state)
        return state


def notify(message: str):
    sns.publish(
        TopicArn=SNS_TOPIC_ARN,
        Subject="[StoreMe] Auto-On Complete",
        Message=message,
    )


def handler(event, context):
    logger.info("Auto-on triggered. Event: %s", event)

    try:
        ec2_state = start_instance()
    except Exception as e:
        logger.error("Failed to start EC2: %s", e)
        ec2_state = f"ERROR: {e}"

    message = (
        f"Auto-on triggered.\n"
        f"EC2 {INSTANCE_ID}: {ec2_state}\n"
        f"Allow ~3 minutes for the app to be ready.\n"
    )
    logger.info(message)
    notify(message)

    return {"statusCode": 200, "body": {"ec2": ec2_state}}
