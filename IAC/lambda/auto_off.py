"""
Lambda: auto_off
Triggered by: EventBridge Scheduler at 12:00 AM PH time (16:00 UTC) daily,
              OR CloudWatch inactivity alarm (no traffic for 30 minutes).
Action: Hibernate the EC2 instance (resumes in ~25s vs ~90s cold boot).
        Falls back to normal stop if hibernation is not configured.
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


def stop_instance():
    response = ec2.describe_instances(InstanceIds=[INSTANCE_ID])
    state = response["Reservations"][0]["Instances"][0]["State"]["Name"]

    if state != "running":
        logger.info("EC2 %s is already in state: %s — skipping.", INSTANCE_ID, state)
        return state

    try:
        ec2.stop_instances(InstanceIds=[INSTANCE_ID], Hibernate=True)
        logger.info("EC2 %s hibernate initiated.", INSTANCE_ID)
        return "hibernating"
    except ec2.exceptions.ClientError as e:
        code = e.response["Error"]["Code"]
        if code in ("UnsupportedHibernationConfiguration", "UnsupportedOperation"):
            logger.warning("Hibernation not available (%s) — falling back to normal stop.", code)
            ec2.stop_instances(InstanceIds=[INSTANCE_ID])
            return "stopping"
        raise


def notify(message: str):
    sns.publish(
        TopicArn=SNS_TOPIC_ARN,
        Subject="[StoreMe] Auto-Off Complete",
        Message=message,
    )


def handler(event, context):
    logger.info("Auto-off triggered. Event: %s", event)

    try:
        ec2_state = stop_instance()
    except Exception as e:
        logger.error("Failed to stop EC2: %s", e)
        ec2_state = f"ERROR: {e}"

    message = (
        f"Auto-off completed.\n"
        f"EC2 {INSTANCE_ID}: {ec2_state}\n"
        f"Resume with start_instances — hibernate resumes in ~25s.\n"
    )
    logger.info(message)
    notify(message)

    return {"statusCode": 200, "body": {"ec2": ec2_state}}
