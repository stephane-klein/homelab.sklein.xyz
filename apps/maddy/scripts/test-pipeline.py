#!/usr/bin/env python3
"""Send test mails through Fastmail SMTP and verify them in all Maddy mailboxes."""

import imaplib
import os
import secrets
import smtplib
import ssl
import sys
import time
from datetime import datetime
from email.message import EmailMessage
from email.utils import formatdate, make_msgid
from pathlib import Path

SMTP_HOST = "smtp.fastmail.com"
SMTP_PORT = 465
IMAP_HOST = os.environ.get("MADDY_TEST_IMAP_HOST", "mail.sklein.internal")
IMAP_PORT = 443
POLL_INTERVAL_SECONDS = 2
IO_TIMEOUT_SECONDS = 30
HOMELAB_CA_PATH = Path(__file__).resolve().parents[3] / "certs/ca/ca.crt"
MAILBOXES = [
    ("simone@mail.stephane-klein.info", "MADDY_SIMONE_PASSWORD"),
    ("wilson@mail.stephane-klein.info", "MADDY_WILSON_PASSWORD"),
    ("oscar@mail.stephane-klein.info", "MADDY_OSCAR_PASSWORD"),
]


def require_env(name):
    value = os.environ.get(name)
    if not value:
        print(
            f"ERROR: {name} is missing. Run this task with "
            "mise run //apps/maddy:test-pipeline.",
            file=sys.stderr,
        )
        raise SystemExit(1)
    return value


def build_message(sender, recipient, subject, token):
    message = EmailMessage()
    message["From"] = sender
    message["To"] = recipient
    message["Subject"] = subject
    message["Date"] = formatdate(localtime=True)
    message["Message-ID"] = make_msgid(domain="mail.stephane-klein.info")
    message["X-Maddy-Pipeline-Test"] = token
    message.set_content(
        "Maddy pipeline test.\n\n"
        f"Token: {token}\n\n"
        "This message was sent through Fastmail SMTP and checked over the "
        "internal Maddy IMAP route.\n"
    )
    return message


def send_via_fastmail(smtp_user, smtp_password, sender, recipient, message):
    context = ssl.create_default_context()
    started = time.monotonic()
    with smtplib.SMTP_SSL(
        SMTP_HOST,
        SMTP_PORT,
        timeout=IO_TIMEOUT_SECONDS,
        context=context,
    ) as smtp:
        smtp.login(smtp_user, smtp_password)
        smtp.send_message(message)
    return time.monotonic() - started


def connect_imap(imap_user, imap_password):
    context = ssl.create_default_context()
    if HOMELAB_CA_PATH.is_file():
        context.load_verify_locations(cafile=str(HOMELAB_CA_PATH))
    # The homelab-ca certificate has no keyUsage extension. Python enables
    # VERIFY_X509_STRICT by default, which rejects that CA. Keep all other
    # checks, including hostname and chain verification.
    context.verify_flags &= ~getattr(ssl, "VERIFY_X509_STRICT", 0)
    imap = imaplib.IMAP4_SSL(
        IMAP_HOST,
        IMAP_PORT,
        ssl_context=context,
        timeout=IO_TIMEOUT_SECONDS,
    )
    imap.login(imap_user, imap_password)
    typ, data = imap.select("INBOX", readonly=True)
    if typ != "OK":
        raise RuntimeError(f"cannot select INBOX: {typ} {data!r}")
    return imap


def wait_for_message(imap, subject, token, timeout_seconds, reconnect=None):
    deadline = time.monotonic() + timeout_seconds
    started = time.monotonic()
    last_uid = None

    while True:
        should_reconnect = False
        try:
            typ, data = imap.uid("SEARCH", None, "SUBJECT", f'"{subject}"')
            if typ != "OK":
                raise RuntimeError(f"IMAP UID SEARCH failed: {typ} {data!r}")

            uids = (data[0] or b"").split()
            if uids:
                uid = uids[-1].decode("ascii")
                last_uid = uid
                typ, fetch_data = imap.uid("FETCH", uid, "(BODY.PEEK[])")
                if typ != "OK":
                    raise RuntimeError(
                        f"IMAP UID FETCH failed: {typ} {fetch_data!r}"
                    )

                raw_parts = []
                for item in fetch_data:
                    if isinstance(item, tuple):
                        raw_parts.append(item[1])
                    elif isinstance(item, bytes):
                        raw_parts.append(item)
                raw_message = b"".join(raw_parts)

                if token.encode("ascii") in raw_message:
                    return uid, time.monotonic() - started, imap
                # A message delivered after INBOX was selected can show up in
                # SEARCH before its body can be fetched. Reconnect for a fresh
                # view and keep polling until the deadline.
                should_reconnect = True
        except (imaplib.IMAP4.error, OSError):
            if reconnect is None:
                raise
            should_reconnect = True

        if should_reconnect and reconnect is not None:
            try:
                imap.logout()
            except Exception:
                pass
            imap = reconnect()

        remaining = deadline - time.monotonic()
        if remaining <= 0:
            if last_uid is not None:
                raise TimeoutError(
                    f"message UID {last_uid} in INBOX does not contain the test token "
                    f"after {timeout_seconds} seconds"
                )
            raise TimeoutError(
                f"no matching message in INBOX after {timeout_seconds} seconds"
            )
        time.sleep(min(POLL_INTERVAL_SECONDS, remaining))


def test_mailbox(index, total, recipient, imap_password, smtp_user, smtp_password, sender, timeout_seconds):
    localpart = recipient.split("@", 1)[0]
    stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
    token = f"{stamp}-{localpart}-{secrets.token_hex(3)}"
    subject = f"Maddy pipeline test {token}"
    message = build_message(sender, recipient, subject, token)

    print(f"--- Mailbox {index}/{total}: {recipient} ---")
    print("  Send through Fastmail SMTP:")
    print(f"    Server:  {SMTP_HOST}:{SMTP_PORT} (TLS)")
    print(f"    User:    {smtp_user}")
    print(f"    From:    {sender}")
    print(f"    Subject: {subject}")

    try:
        elapsed = send_via_fastmail(
            smtp_user, smtp_password, sender, recipient, message
        )
    except Exception as exc:
        print(f"ERROR: {recipient}: Fastmail SMTP submission failed: {exc}", file=sys.stderr)
        return None

    print(f"    Fastmail accepted the message in {elapsed:.1f}s")
    print("  Read back through Maddy IMAP:")
    print(f"    Endpoint: {IMAP_HOST}:{IMAP_PORT} (TLS through Netbird and internal ingress)")

    imap = None
    try:
        imap = connect_imap(recipient, imap_password)
        print("    Authenticated on INBOX")
        print(f"    Waiting up to {timeout_seconds}s for the message...")
        uid, elapsed, imap = wait_for_message(
            imap,
            subject,
            token,
            timeout_seconds,
            reconnect=lambda: connect_imap(recipient, imap_password),
        )
    except TimeoutError as exc:
        print(f"ERROR: {recipient}: {exc}", file=sys.stderr)
        print(
            "Fastmail accepted the mail, but it did not reach Maddy in time. "
            "Check Fastmail for a bounce or delayed delivery, then run: "
            "mise run //apps/maddy:status",
            file=sys.stderr,
        )
        return None
    except Exception as exc:
        print(f"ERROR: {recipient}: Maddy IMAP verification failed: {exc}", file=sys.stderr)
        return None
    finally:
        if imap is not None:
            try:
                imap.logout()
            except Exception:
                pass

    print(f"    Found UID {uid} after {elapsed:.1f}s")
    print(f"    Test token present in the message: {token}")
    print()
    return uid, subject


def main():
    smtp_password = require_env("MADDY_TEST_FASTMAIL_SMTP_PASSWORD")
    smtp_user = os.environ.get(
        "MADDY_TEST_FASTMAIL_SMTP_USER", "stephane_klein@fastmail.com"
    )
    sender = os.environ.get("MADDY_TEST_FROM", "contact@stephane-klein.info")
    timeout_seconds = int(os.environ.get("MADDY_TEST_TIMEOUT", "180"))

    mailboxes = []
    for address, password_var in MAILBOXES:
        mailboxes.append((address, require_env(password_var)))

    print("=== Testing Maddy pipeline ===")
    results = []
    for index, (recipient, imap_password) in enumerate(mailboxes, 1):
        result = test_mailbox(
            index,
            len(mailboxes),
            recipient,
            imap_password,
            smtp_user,
            smtp_password,
            sender,
            timeout_seconds,
        )
        if result is None:
            return 1
        uid, subject = result
        results.append((recipient, uid, subject))

    print("=== Done ===")
    for recipient, uid, subject in results:
        print(f"  {recipient}: UID {uid} ({subject})")
    print("  Each message stays in its INBOX and is not marked as read.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
