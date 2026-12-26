# `OrganizationService.AddOrganizationDomain`

This slice exposes the stable v2 `OrganizationService.AddOrganizationDomain` operation through the typed library and endpoint command.

Official reference: <https://zitadel.com/docs/reference/api/org/zitadel.org.v2.OrganizationService.AddOrganizationDomain>

## Request discovery

The request is the generated `AddOrganizationDomainRequest` protobuf shape; no CLI field schema is duplicated. Discover its current fields from the generated descriptor/types, then pass protobuf JSON directly:

```sh
zitadel-cli organizations add-organization-domain \
  --request-json '{"organizationId":"organization-id","domain":"example.com"}'
```

Set `isVerified` to `true` to add the domain as verified without DNS or HTTP verification. This also marks an already
added, pending domain as verified. It requires the `org.domain.verify` permission, which the instance roles `IAM_OWNER`
and `IAM_ORG_MANAGER` have by default:

```sh
zitadel-cli organizations add-organization-domain \
  --request-json '{"organizationId":"organization-id","domain":"example.com","isVerified":true}'
```

Use `--request-file path/to/request.json` for a checked-in request. The flags `--base-url`, `--token`, and `--env-file` override the corresponding `ZITADEL_BASE_URL` and `ZITADEL_TOKEN` values with precedence: flags, process environment, then the explicitly selected `.env` file. Output defaults to JSON; use `--output yaml` for YAML.
