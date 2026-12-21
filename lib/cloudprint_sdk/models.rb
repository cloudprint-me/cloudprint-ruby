# frozen_string_literal: true

module CloudPrintSDK
  LanguageProfile = Record.define(
    language: String,
    version: [:nullable, String],
    supported_commands: [:list, String],
    max_bitmap_width_dots: [:nullable, Integer],
    max_bitmap_height_dots: [:nullable, Integer],
    compression_modes: [:list, String],
    codepage: [:nullable, String]
  )

  MediaSize = Record.define(
    width_mm: :number,
    height_mm: :number
  )

  MediaProfile = Record.define(
    width_mm: :number,
    height_mm: :number,
    dpi: Integer,
    orientation: String,
    feed_type: [:nullable, String],
    darkness: [:nullable, Integer],
    speed: [:nullable, Integer]
  )

  PrinterCapabilities = Record.define(
    backend: String,
    language_profiles: [:list, LanguageProfile],
    supports_custom_media: :boolean,
    supports_orientation: :boolean,
    supports_copies: :boolean,
    supports_duplex: :boolean,
    supports_color: :boolean,
    supports_scaling: :boolean,
    supports_offsets: :boolean,
    supports_printable_area: :boolean,
    supported_dpi: [:list, Integer],
    supported_media_sizes: [:list, MediaSize],
    supported_feed_types: [:list, String],
    darkness_min: [:nullable, Integer],
    darkness_max: [:nullable, Integer],
    speed_min: [:nullable, Integer],
    speed_max: [:nullable, Integer]
  )

  PrinterEndpoint = Record.define(
    system_print_available: :boolean,
    raw_passthrough_available: :boolean,
    configuration_issue: [:nullable, String],
    os: [:nullable, String],
    driver_name: [:nullable, String],
    port_name: [:nullable, String],
    print_processor: [:nullable, String],
    data_type: [:nullable, String],
    connection_type: [:nullable, String],
    default_media_profile_id: [:nullable, String],
    default_media_profile: [:nullable, MediaProfile]
  )

  PrinterStatusEvidence = Record.define(
    source: String,
    reasons: [:list, String],
    accepting_jobs: [:optional, [:nullable, :boolean]],
    queued_jobs: [:optional, [:nullable, Integer]]
  )

  Printer = Record.define(
    printer_id: :uuid,
    agent_id: :uuid,
    local_identifier: String,
    name: String,
    status: String,
    last_seen_at: [:nullable, :time],
    agent_name: [:nullable, String],
    agent_hostname: [:nullable, String],
    agent_status: [:nullable, String],
    agent_last_seen_at: [:nullable, :time],
    capabilities: PrinterCapabilities,
    endpoint: PrinterEndpoint,
    status_evidence: PrinterStatusEvidence
  )

  AgentUpdate = Record.define(
    status: String,
    current_version: [:nullable, String],
    latest_version: [:nullable, String],
    latest_update_version: [:optional, [:nullable, String]],
    latest_commit: [:optional, [:nullable, String]],
    minimum_supported_version: [:nullable, String],
    channel: String,
    required: :boolean
  )

  Agent = Record.define(
    agent_id: :uuid,
    name: String,
    status: String,
    agent_instance_id: [:nullable, String],
    hostname: [:nullable, String],
    version: [:nullable, String],
    build_flavor: String,
    update: AgentUpdate,
    last_seen_at: [:nullable, :time]
  )

  AccountContext = Record.define(
    account_id: :uuid,
    account_name: String,
    client_app_id: [:optional, [:nullable, :uuid]],
    client_app_name: [:optional, [:nullable, String]],
    application_id: [:optional, [:nullable, :uuid]],
    application_name: [:optional, [:nullable, String]],
    authorization_mode: String,
    installation_id: [:nullable, :uuid],
    scopes: [:optional, [:list, String]],
    permissions: [:optional, [:list, String]]
  )

  Document = Record.define(
    document_id: :uuid,
    original_filename: String,
    mime_type: String,
    document_format: String,
    document_raw_language: [:nullable, String],
    size_bytes: Integer
  )

  PrintJob = Record.define(
    print_job_id: :uuid,
    document_id: :uuid,
    document_mime_type: String,
    document_format: String,
    document_raw_language: [:nullable, String],
    printer_id: :uuid,
    status: String,
    copies: Integer,
    intent: String,
    color_mode: String,
    duplex_mode: String,
    media_width_mm: [:nullable, :number],
    media_height_mm: [:nullable, :number],
    dpi: [:nullable, Integer],
    scale_mode: String,
    orientation: String,
    offset_x_mm: :number,
    offset_y_mm: :number,
    margin_top_mm: :number,
    margin_right_mm: :number,
    margin_bottom_mm: :number,
    margin_left_mm: :number,
    created_at: :time,
    reserved_at: [:nullable, :time],
    started_at: [:nullable, :time],
    completed_at: [:nullable, :time],
    failure_reason: [:nullable, String]
  ) do
    def terminal?
      %w[printed failed cancelled].include?(status)
    end
  end

  Installer = Record.define(
    filename: String,
    platform: String,
    architecture: String,
    format: String,
    size_bytes: Integer,
    sha256: String,
    supports_browser_launch: [:optional, :boolean],
    compatibility_alias: [:optional, :boolean],
    download_url: String
  )

  Release = Record.define(
    version: String,
    channel: String,
    published_at: [:nullable, :time],
    installers: [:list, Installer]
  )

  ReleaseCatalog = Record.define(
    available: :boolean,
    channel: [:nullable, String],
    releases: [:list, Release],
    unavailable_reason: [:optional, [:nullable, String]]
  )

  AccountHealth = Record.define(
    agent_count: Integer,
    online_agent_count: Integer,
    printer_count: Integer,
    online_printer_count: Integer,
    last_seen_at: [:nullable, :time]
  )

  ManagedAccount = Record.define(
    relationship_id: :uuid,
    developer_account_id: :uuid,
    cloudprint_account_id: :uuid,
    external_customer_id: String,
    name: String,
    application_id: :uuid,
    installation_id: [:nullable, :uuid],
    agent_enrollment_id: [:nullable, :uuid],
    agent_onboarding_expires_at: [:nullable, :time],
    agent_onboarding_url: [:nullable, String],
    onboarding_status: String,
    status: String,
    created_at: :time,
    updated_at: :time,
    health: [:optional, AccountHealth]
  ) do
    def ready_to_print?
      status == "active" && !health.nil? && health.online_agent_count.positive? && health.online_printer_count.positive?
    end
  end

  IssuedInvitation = Record.define(
    agent_enrollment_id: :uuid,
    expires_at: :time,
    agent_onboarding_url: String,
    status: String
  )

  Invitation = Record.define(
    agent_enrollment_id: :uuid,
    name: String,
    status: String,
    expires_at: :time,
    created_at: :time,
    agent_id: [:nullable, :uuid],
    claimed_at: [:nullable, :time],
    revoked_at: [:nullable, :time]
  )

  ManagedAgent = Record.define(
    agent_id: :uuid,
    name: String,
    status: String,
    agent_instance_id: [:nullable, String],
    hostname: [:nullable, String],
    version: [:nullable, String],
    last_seen_at: [:nullable, :time],
    created_at: [:nullable, :time],
    revoked_at: [:nullable, :time]
  )

  Usage = Record.define(
    period: String,
    starts_at: :time,
    ends_at: :time,
    managed_accounts: Integer,
    active_agents: Integer,
    print_jobs: Integer
  )
end
