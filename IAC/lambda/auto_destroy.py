"""
Lambda: auto_destroy
Triggered by: SNS topic (budget_breach) when AWS Budget hits the limit.
Action:
  1. Stop EC2 instance (halts per-hour billing immediately)
  2. Send alert email with what was done and next steps
  3. Does NOT delete infrastructure — just stops the meter.
     Full teardown requires: terraform destroy (manual)
"""

import os
import boto3
import logging
import json

logger = logging.getLogger()
logger.setLevel(logging.INFO)

INSTANCE_ID   = os.environ["EC2_INSTANCE_ID"]
SNS_TOPIC_ARN = os.environ["SNS_TOPIC_ARN"]

ec2 = boto3.client("ec2")
sns = boto3.client("sns")


def stop_instance():
    response = ec2.describe_instances(InstanceIds=[INSTANCE_ID])
    state = response["Reservations"][0]["Instances"][0]["State"]["Name"]

    if state == "running":
        ec2.stop_instances(InstanceIds=[INSTANCE_ID])
        logger.info("EC2 stopped.")
        return "stopping"
    else:
        logger.info("EC2 already in state: %s", state)
        return state


def notify(subject: str, message: str):
    sns.publish(TopicArn=SNS_TOPIC_ARN, Subject=subject, Message=message)


def handler(event, context):
    logger.info("AUTO-DESTROY triggered by budget breach. Event: %s", json.dumps(event))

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
        ec2_state = stop_instance()
    except Exception as e:
        logger.error("Failed to stop EC2: %s", e)
        ec2_state = f"ERROR: {e}"

    alert_message = (
        f"BUDGET BREACH -- Auto-destroy triggered\n\n"
        f"{budget_message}\n"
        f"Actions taken:\n"
        f"  EC2 {INSTANCE_ID} -> {ec2_state}\n\n"
        f"Hourly EC2 billing has been stopped.\n\n"
        f"Remaining charges (still running 24/7):\n"
        f"  - EBS volumes: ~$0.08/GB/month\n"
        f"  - S3, Secrets, KMS: flat storage fees\n\n"
        f"To fully stop ALL charges:\n"
        f"  cd IAC && terraform destroy\n\n"
        f"To restart the app:\n"
        f"  Invoke Lambda: {INSTANCE_ID}-auto-on\n"
    )

    logger.warning(alert_message)
    notify("[StoreMe] BUDGET BREACH -- Resources stopped", alert_message)

    return {"statusCode": 200, "body": {"ec2": ec2_state}}
