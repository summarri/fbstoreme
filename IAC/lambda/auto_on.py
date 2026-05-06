"""
Lambda: auto_on
Triggered by:
  1. Cloudflare Worker HTTP POST — user hit the URL while EC2 is down
  2. EventBridge EC2 State Change — instance just reached 'stopped'

Decision table:
  HTTP  + stopped  → start immediately (hibernate resume ~25s)
  HTTP  + stopping → force-stop immediately, then EventBridge handles start (cold boot ~90s)
  HTTP  + running  → nothing
  EB    + stopped  → start only if wake flag is set (user was waiting)
  EB    + stopped  → skip if no wake flag (legitimate midnight shutdown)
"""

import os
import time
import boto3
import logging

logger = logging.getLogger()
logger.setLevel(logging.INFO)

INSTANCE_ID          = os.environ["EC2_INSTANCE_ID"]
SNS_TOPIC_ARN        = os.environ["SNS_TOPIC_ARN"]
LAMBDA_INVOKE_SECRET = os.environ.get("LAMBDA_INVOKE_SECRET", "")
WAKE_FLAG_PARAM      = os.environ.get("WAKE_FLAG_PARAM", "/storeme/wake-requested")
WAKE_FLAG_TTL        = 600  # seconds — flag older than 10 min means no user is waiting

ec2 = boto3.client("ec2")
sns = boto3.client("sns")
ssm = boto3.client("ssm")


def get_instance_state():
    response = ec2.describe_instances(InstanceIds=[INSTANCE_ID])
    return response["Reservations"][0]["Instances"][0]["State"]["Name"]


def set_wake_flag():
    """Record that a user triggered a wake. EventBridge checks this before starting."""
    try:
        ssm.put_parameter(
            Name=WAKE_FLAG_PARAM,
            Value=str(int(time.time())),
            Type="String",
            Overwrite=True,
        )
        logger.info("Wake flag set.")
    except Exception as e:
        logger.warning("Could not set wake flag: %s", e)


def check_wake_flag():
    """Return True if a user triggered wake within the last WAKE_FLAG_TTL seconds."""
    try:
        param = ssm.get_parameter(Name=WAKE_FLAG_PARAM)
        age = int(time.time()) - int(param["Parameter"]["Value"])
        logger.info("Wake flag age: %ds (TTL=%ds)", age, WAKE_FLAG_TTL)
        return age < WAKE_FLAG_TTL
    except ssm.exceptions.ParameterNotFound:
        logger.info("No wake flag — skipping start.")
        return False
    except Exception as e:
        logger.warning("Could not read wake flag: %s", e)
        return False


def clear_wake_flag():
    try:
        ssm.delete_parameter(Name=WAKE_FLAG_PARAM)
    except Exception:
        pass


def do_start():
    ec2.start_instances(InstanceIds=[INSTANCE_ID])
    logger.info("EC2 %s start initiated.", INSTANCE_ID)
    clear_wake_flag()


def notify(message: str):
    sns.publish(
        TopicArn=SNS_TOPIC_ARN,
        Subject="[StoreMe] Auto-On Triggered",
        Message=message,
    )


def handle_http(event):
    """
    User hit the URL — EC2 appears down.
    Set wake flag so EventBridge knows a user is waiting, then act on current state.
    """
    token = event.get("headers", {}).get("x-invoke-token", "")
    if LAMBDA_INVOKE_SECRET and token != LAMBDA_INVOKE_SECRET:
        logger.warning("Rejected: invalid X-Invoke-Token.")
        return {"statusCode": 403, "body": "Forbidden"}

    set_wake_flag()

    state = get_instance_state()
    logger.info("EC2 %s state on HTTP trigger: %s", INSTANCE_ID, state)

    if state == "running":
        logger.info("Already running.")
        return {"statusCode": 200, "body": "already_running"}

    if state in ("pending", "rebooting", "starting"):
        logger.info("Already transitioning (%s).", state)
        return {"statusCode": 200, "body": state}

    if state == "stopping":
        # Instance is mid-hibernation. A user is actively waiting.
        # Force-stop immediately — abandons the partial RAM dump safely.
        # Linux detects the corrupted hibernation image on next boot and
        # falls back to a clean cold boot automatically.
        # Cold boot (~90s) beats waiting for hibernation to finish (~5min).
        logger.info("EC2 is stopping — force-stopping for faster cold boot.")
        ec2.stop_instances(InstanceIds=[INSTANCE_ID], Force=True)
        # EventBridge will fire when the instance reaches 'stopped' and
        # call start_instances at that point.
        return {"statusCode": 200, "body": "force_stopped_cold_boot_incoming"}

    if state == "stopped":
        do_start()
        notify(
            f"Auto-on triggered by user request.\n"
            f"EC2 {INSTANCE_ID} starting (hibernate resume ~25s).\n"
        )
        return {"statusCode": 200, "body": "starting"}

    return {"statusCode": 200, "body": state}


def handle_eventbridge(event):
    """
    EC2 just reached 'stopped' — either from natural hibernation or force-stop.
    Start only if a user is waiting (wake flag set).
    """
    detail      = event.get("detail", {})
    new_state   = detail.get("state", "")
    instance_id = detail.get("instance-id", "")

    logger.info("EventBridge: instance %s → '%s'", instance_id, new_state)

    if instance_id != INSTANCE_ID or new_state != "stopped":
        return

    if not check_wake_flag():
        logger.info("No wake flag — legitimate shutdown. Leaving instance stopped.")
        return

    logger.info("Wake flag active — user is waiting. Starting instance.")
    do_start()
    notify(
        f"Auto-on via EventBridge.\n"
        f"EC2 {INSTANCE_ID} starting.\n"
        f"App ready in ~90s (cold boot) or ~25s (hibernate resume).\n"
    )


def handler(event, context):
    logger.info("auto_on invoked. Event: %s", event)

    if (event.get("source") == "aws.ec2" and
            event.get("detail-type") == "EC2 Instance State-change Notification"):
        handle_eventbridge(event)
        return {"statusCode": 200, "body": "eventbridge_handled"}

    return handle_http(event)
