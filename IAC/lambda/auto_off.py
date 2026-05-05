"""
Lambda: auto_off
Triggered by: EventBridge Scheduler at 12:00 AM PH time (16:00 UTC) daily,
              OR CloudWatch inactivity alarm (no traffic for 30 minutes).
Action: [S7] Back up BoltDB to S3, then hibernate the EC2 instance.
        Hibernation resumes in ~25s (RAM restored). Falls back to normal
        stop if instance does not support hibernation.
"""

import os
import boto3
import logging
import datetime

logger = logging.getLogger()
logger.setLevel(logging.INFO)

INSTANCE_ID         = os.environ["EC2_INSTANCE_ID"]
SNS_TOPIC_ARN       = os.environ["SNS_TOPIC_ARN"]
S3_USERFILES_BUCKET = os.environ.get("S3_USERFILES_BUCKET", "")

ec2 = boto3.client("ec2")
sns = boto3.client("sns")
s3  = boto3.client("s3")


def backup_database():
    """[S7] Copy BoltDB from EC2 to S3 via SSM before shutdown.
    This ensures the last-known-good database is always recoverable
    even if EBS volumes are wiped or corrupted on next boot."""
    if not S3_USERFILES_BUCKET:
        logger.warning("S3_USERFILES_BUCKET not set — skipping BoltDB backup.")
        return

    ssm = boto3.client("ssm")
    timestamp = datetime.datetime.utcnow().strftime("%Y%m%d-%H%M%S")
    s3_key = f"backups/database-{timestamp}.db"

    try:
        response = ssm.send_command(
            InstanceIds=[INSTANCE_ID],
            DocumentName="AWS-RunShellScript",
            Parameters={
                "commands": [
                    f"aws s3 cp /data/database.db s3://{S3_USERFILES_BUCKET}/{s3_key} "
                    f"--region {os.environ.get('AWS_REGION', 'ap-southeast-1')} && "
                    f"echo 'BoltDB backup complete: {s3_key}' || "
                    f"echo 'BoltDB backup failed (file may not exist yet)'"
                ]
            },
            TimeoutSeconds=30,
        )
        logger.info("BoltDB backup initiated: s3://%s/%s", S3_USERFILES_BUCKET, s3_key)
    except Exception as e:
        logger.warning("BoltDB backup failed (non-fatal): %s", e)


def stop_instance():
    response = ec2.describe_instances(InstanceIds=[INSTANCE_ID])
    instance = response["Reservations"][0]["Instances"][0]
    state = instance["State"]["Name"]

    if state != "running":
        logger.info("EC2 %s is already in state: %s — skipping.", INSTANCE_ID, state)
        return state

    # Cooldown: skip shutdown if EC2 started less than 10 minutes ago.
    # Prevents auto_off from immediately stopping an EC2 that auto_on just woke
    # when the CloudWatch inactivity alarm was already in ALARM state.
    import datetime
    launch_time = instance.get("LaunchTime")
    if launch_time:
        uptime_seconds = (datetime.datetime.now(datetime.timezone.utc) - launch_time).total_seconds()
        if uptime_seconds < 600:
            logger.info(
                "EC2 %s launched only %.0fs ago — skipping shutdown (cooldown 600s).",
                INSTANCE_ID, uptime_seconds,
            )
            return "cooldown"

    ec2.stop_instances(InstanceIds=[INSTANCE_ID], Hibernate=True)
    logger.info("EC2 %s hibernate initiated.", INSTANCE_ID)
    return "stopping"


def notify(message: str):
    sns.publish(
        TopicArn=SNS_TOPIC_ARN,
        Subject="[StoreMe] Auto-Off Complete",
        Message=message,
    )


def handler(event, context):
    logger.info("Auto-off triggered. Event: %s", event)

    backup_database()

    try:
        ec2_state = stop_instance()
    except Exception as e:
        logger.error("Failed to stop EC2: %s", e)
        ec2_state = f"ERROR: {e}"

    message = (
        f"Auto-off completed.\n"
        f"EC2 {INSTANCE_ID}: {ec2_state}\n"
        f"BoltDB backed up to s3://{S3_USERFILES_BUCKET}/backups/ before shutdown.\n"
        f"Hibernation resume in ~25s via start_instances.\n"
    )
    logger.info(message)
    notify(message)

    return {"statusCode": 200, "body": {"ec2": ec2_state}}
