import { describe, expect, test } from "bun:test"
import { create, fromJson, toJson } from "@bufbuild/protobuf"
import { AddOrgDomainRequestSchema } from "../src/generated/zitadel/management_pb.js"
import { SetUpOrgRequest_OrgSchema } from "../src/generated/zitadel/admin_pb.js"

describe("generated is_verified contract fields", () => {
  test("management v1 AddOrgDomainRequest exposes isVerified", () => {
    expect(AddOrgDomainRequestSchema.typeName).toBe("zitadel.management.v1.AddOrgDomainRequest")

    const request = create(AddOrgDomainRequestSchema, { domain: "example.com", isVerified: true })
    expect(request.isVerified).toBe(true)

    const parsed = fromJson(AddOrgDomainRequestSchema, { domain: "example.com", isVerified: true })
    expect(parsed.isVerified).toBe(true)
    expect(toJson(AddOrgDomainRequestSchema, parsed)).toEqual({ domain: "example.com", isVerified: true })
  })

  test("admin v1 SetUpOrgRequest.Org exposes nested isDomainVerified", () => {
    const org = create(SetUpOrgRequest_OrgSchema, { name: "org", isDomainVerified: true })
    expect(org.isDomainVerified).toBe(true)
    expect(toJson(SetUpOrgRequest_OrgSchema, org)).toEqual({ name: "org", isDomainVerified: true })
  })
})
