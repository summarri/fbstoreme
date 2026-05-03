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

INSTANCE_ID          = os.environ["EC2_INSTANCE_ID"]
SNS_TOPIC_ARN        = os.environ["SNS_TOPIC_ARN"]
LAMBDA_INVOKE_SECRET = os.environ.get("LAMBDA_INVOKE_SECRET", "")

ec2 = boto3.client("ec2")
sns = boto3.client("sns")


def start_instance():
    response = ec2.describe_instances(InstanceIds=[INSTANCE_ID])
    state = response["Reservations"][0]["Instances"][0]["State"]["Name"]

    if state == "running":
        logger.info("EC2 %s is already running.", INSTANCE_ID)
        return "already_running"

    if state in ("pending", "rebooting"):
        logger.info("EC2 %s is already transitioning (%s).", INSTANCE_ID, state)
        return state

    if state == "stopping":
        # auto_off fired just before this call. Wait for hibernation to finish
        # (≤30s) then start. Lambda timeout is 60s so there is enough headroom.
        logger.info("EC2 %s is stopping — waiting for it to reach stopped...", INSTANCE_ID)
        waiter = ec2.get_waiter("instance_stopped")
        waiter.wait(
            InstanceIds=[INSTANCE_ID],
            WaiterConfig={"Delay": 5, "MaxAttempts": 10},  # up to 50s
        )
        logger.info("EC2 %s reached stopped state. Starting now.", INSTANCE_ID)

    # Covers "stopped" directly and the fall-through from "stopping" above.
    ec2.start_instances(InstanceIds=[INSTANCE_ID])
    logger.info("EC2 %s start initiated.", INSTANCE_ID)
    return "starting"


def notify(message: str):
    sns.publish(
        TopicArn=SNS_TOPIC_ARN,
        Subject="[StoreMe] Auto-On Complete",
        Message=message,
    )


def handler(event, context):
    logger.info("Auto-on triggered. Event: %s", event)

    # Validate shared secret when called via Function URL (HTTP event).
    # Console test invocations have no headers and bypass this check intentionally.
    if isinstance(event, dict) and "headers" in event:
        token = event["headers"].get("x-invoke-token", "")
        if not LAMBDA_INVOKE_SECRET or token != LAMBDA_INVOKE_SECRET:
            logger.warning("Rejected invocation: invalid or missing X-Invoke-Token.")
            return {"statusCode": 403, "body": "Forbidden"}

    try:
        ec2_state = start_instance()
    except Exception as e:
        logger.error("Failed to start EC2: %s", e)
        ec2_state = f"ERROR: {e}"

    # Only notify when the instance actually needed to be started.
    # "already_running" and transitional states don't warrant an email.
    if ec2_state == "starting":
        message = (
            f"Auto-on triggered.\n"
            f"EC2 {INSTANCE_ID}: {ec2_state}\n"
            f"Allow ~3 minutes for the app to be ready.\n"
        )
        logger.info(message)
        notify(message)
    else:
        logger.info("EC2 state: %s — skipping SNS notification.", ec2_state)

    return {"statusCode": 200, "body": ec2_state}
