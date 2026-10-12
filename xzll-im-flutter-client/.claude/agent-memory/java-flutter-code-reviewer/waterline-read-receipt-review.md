---
name: Waterline Read Receipt Refactoring Review
description: Code review findings for the waterline (水位线) read receipt refactoring across server, SDK, and client
type: project
---

## Waterline Read Receipt Refactoring (2026-05-11)

**What**: Replaced per-message ACK (status=4) with a single READ_RECEIPT carrying lastReadMsgId that batch-marks all messages as read.

**Key findings**:
- P0 compile error: `_markHistoryMessagesAsRead` deleted but 4 call sites remain in `chat_logic.dart` (lines 1004, 1036, 1065, 1191)
- P0 data loss: Proto `chatId` field is `fixed64` but actual values are composite strings like "100-1-123-456". SDK `_chatIdToNumeric` returns ZERO for composite IDs. ReadReceiptPush carries chatId=0, SDK cannot match to correct conversation.
- P1 double execution: In cross-server scenario, both `exchange()` and `receiveAndSendMsg()` execute Redis clear + MQ send, causing duplicate MQ events

**Why**: This was the first comprehensive review of this refactoring across all three codebases (server/SDK/client).

**How to apply**: When reviewing future changes to this read receipt flow, verify that cross-server forwarding does not duplicate side effects, and that proto field types match actual data semantics.
