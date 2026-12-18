import { type DescMessage, fromJsonString, type MessageShape } from "@bufbuild/protobuf"
import type { Result } from "#result"
import { createResult, createResultError } from "#result"

export function messageRequestParse<Desc extends DescMessage>(schema: Desc, json: string): Result<MessageShape<Desc>> {
  const op = "messageRequestParse"

  try {
    return createResult(fromJsonString(schema, json))
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error)
    return createResultError(op, message)
  }
}
