import { describe, expect, test } from "bun:test"
import { create, fromJson, toJson } from "@bufbuild/protobuf"
import { messageSerialize } from "../src/index.js"
import {
  EmailProviderRestrictionsSchema as V1EmailProviderRestrictionsSchema,
  EmailProviderSchema,
} from "../src/generated/zitadel/settings_pb.js"
import {
  EmailProviderRestrictionsSchema,
  EmailProviderSendingLimitSchema,
} from "../src/generated/zitadel/settings/v2/email_provider_pb.js"
import { GetGeneralSettingsResponseSchema } from "../src/generated/zitadel/settings/v2/settings_service_pb.js"
import * as legacyV1 from "../src/legacy_v1/index.js"
import * as stableRoot from "../src/index.js"
import * as v2 from "../src/v2/index.js"

const restrictedJson = {
  customHtmlRestricted: true,
  sendingLimit: { count: 100, window: "86400s" },
  reservedRecipientDomainsSuppressed: true,
}

describe("email provider restrictions", () => {
  test("v2 settings namespace exposes the restriction and sending limit schemas", () => {
    expect(v2.settings.EmailProviderRestrictionsSchema.typeName).toBe("zitadel.settings.v2.EmailProviderRestrictions")
    expect(v2.settings.EmailProviderSendingLimitSchema.typeName).toBe("zitadel.settings.v2.EmailProviderSendingLimit")
    expect(v2.settings.GetGeneralSettingsResponseSchema.typeName).toBe("zitadel.settings.v2.GetGeneralSettingsResponse")
  })

  test("v2 GetGeneralSettingsResponse exposes email_provider_restrictions as field 6", () => {
    const field = GetGeneralSettingsResponseSchema.fields.find(({ name }) => name === "email_provider_restrictions")

    expect(field?.number).toBe(6)
    expect(field?.fieldKind).toBe("message")
    expect(field?.message?.typeName).toBe("zitadel.settings.v2.EmailProviderRestrictions")
  })

  test("v2 restrictions round-trip through protobuf JSON with camelCase field names", () => {
    const restrictions = fromJson(EmailProviderRestrictionsSchema, restrictedJson)
    const json = toJson(EmailProviderRestrictionsSchema, restrictions)

    expect(json).toEqual(restrictedJson)
    expect(restrictions.sendingLimit?.count).toBe(100)
    expect(restrictions.sendingLimit?.window?.seconds).toBe(86400n)
  })

  test("v2 general settings response serializes restrictions as a nested object", () => {
    const response = create(GetGeneralSettingsResponseSchema, {
      defaultOrgId: "example-org",
      defaultLanguage: "en",
      emailProviderRestrictions: fromJson(EmailProviderRestrictionsSchema, restrictedJson),
    })
    const result = messageSerialize(GetGeneralSettingsResponseSchema, response, "json")

    expect(result.success).toBe(true)
    if (!result.success) return
    expect(JSON.parse(result.data)).toMatchObject({ emailProviderRestrictions: restrictedJson })
  })

  test("v2 general settings response omits restrictions when the provider is not restricted", () => {
    const response = create(GetGeneralSettingsResponseSchema, { defaultOrgId: "example-org" })

    expect(response.emailProviderRestrictions).toBeUndefined()
    expect(toJson(GetGeneralSettingsResponseSchema, response)).not.toHaveProperty("emailProviderRestrictions")
  })

  test("v2 sending limit is created with count and window", () => {
    const limit = create(EmailProviderSendingLimitSchema, { count: 5, window: { seconds: 3600n } })

    expect(toJson(EmailProviderSendingLimitSchema, limit)).toEqual({ count: 5, window: "3600s" })
  })

  test("v1 EmailProvider exposes restrictions as field 7 and serializes it", () => {
    const field = EmailProviderSchema.fields.find(({ name }) => name === "restrictions")

    expect(field?.number).toBe(7)
    expect(field?.fieldKind).toBe("message")

    const provider = fromJson(EmailProviderSchema, {
      id: "example-provider",
      restrictions: { customHtmlRestricted: false, reservedRecipientDomainsSuppressed: true },
    })
    expect(toJson(EmailProviderSchema, provider)).toMatchObject({
      id: "example-provider",
      restrictions: { reservedRecipientDomainsSuppressed: true },
    })
  })

  test("v1 restrictions use the v1 sending limit message", () => {
    const restrictions = fromJson(V1EmailProviderRestrictionsSchema, {
      sendingLimit: { count: 10, window: "60s" },
    })

    expect(restrictions.sendingLimit?.count).toBe(10)
    expect(restrictions.sendingLimit?.window?.seconds).toBe(60n)
    expect(restrictions.customHtmlRestricted).toBe(false)
  })

  test("legacy v1 barrel exposes the v1 email provider types, not the stable root barrel", () => {
    expect(legacyV1.EmailProviderSchema.typeName).toBe("zitadel.settings.v1.EmailProvider")
    expect(legacyV1.EmailProviderRestrictionsSchema.typeName).toBe("zitadel.settings.v1.EmailProviderRestrictions")
    expect(legacyV1.EmailProviderSendingLimitSchema.typeName).toBe("zitadel.settings.v1.EmailProviderSendingLimit")
    expect("EmailProviderSchema" in stableRoot).toBe(false)
    expect("EmailProviderRestrictionsSchema" in stableRoot).toBe(false)
  })
})
