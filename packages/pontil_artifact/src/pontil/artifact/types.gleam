//// Public data types for artifact operations.

import gleam/option.{type Option}

/// An Actions Results artifact service operation.
pub type ArtifactServiceMethod {
  CreateArtifact
  FinalizeArtifact
  ListArtifacts
  GetSignedArtifactUrl
  DeleteArtifact
}

/// An Azure Blob service operation.
pub type BlobServiceMethod {
  PutBlock
  PutBlockList
  GetBlob
}

/// A GitHub REST artifact operation.
pub type GitHubServiceMethod {
  GitHubListArtifacts
  GitHubDeleteArtifact
  GitHubDownloadArtifact
}

/// The logical service operation for an HTTP request.
pub type RequestTarget {
  ArtifactService(ArtifactServiceMethod)
  BlobService(BlobServiceMethod)
  GitHubService(GitHubServiceMethod)
}

/// Returns the wire name of an artifact service method.
pub fn artifact_service_method_name(method: ArtifactServiceMethod) -> String {
  case method {
    CreateArtifact -> "CreateArtifact"
    FinalizeArtifact -> "FinalizeArtifact"
    ListArtifacts -> "ListArtifacts"
    GetSignedArtifactUrl -> "GetSignedArtifactURL"
    DeleteArtifact -> "DeleteArtifact"
  }
}

/// Returns the Azure name of a blob service method.
pub fn blob_service_method_name(method: BlobServiceMethod) -> String {
  case method {
    PutBlock -> "Put Block"
    PutBlockList -> "Put Block List"
    GetBlob -> "Get Blob"
  }
}

/// An internal artifact lookup selector shared by service clients.
@internal
pub type ArtifactSelector {
  ById(Int)
  ByName(String)
}

/// Returns the GitHub REST operation name.
pub fn github_service_method_name(method: GitHubServiceMethod) -> String {
  case method {
    GitHubListArtifacts -> "list artifacts"
    GitHubDeleteArtifact -> "delete artifact"
    GitHubDownloadArtifact -> "get artifact download URL"
  }
}

/// Metadata for an artifact.
pub type Artifact {
  Artifact(
    created_at: Option(String),
    digest: Option(String),
    id: Int,
    name: String,
    size: Int,
  )
}

/// The result of uploading an artifact.
pub type UploadArtifactResponse {
  UploadArtifactResponse(
    /// The artifact's service ID.
    id: Int,
    /// The uploaded size in bytes.
    size: Int,
    /// The SHA256 digest as lowercase hexadecimal.
    digest: String,
  )
}

/// The result of downloading an artifact.
pub type DownloadArtifactResponse {
  DownloadArtifactResponse(
    /// The directory containing the downloaded artifact.
    download_path: String,
    /// Whether the downloaded digest differs from the expected digest.
    ///
    /// This is `False` when neither an expected hash nor an artifact digest
    /// was available.
    digest_mismatch: Bool,
    /// The expected digest, normalized as `sha256:<lowercase hex>`.
    expected_digest: Option(String),
    /// The downloaded content digest, normalized as `sha256:<lowercase hex>`.
    actual_digest: String,
  )
}

/// The result of deleting an artifact.
pub type DeleteArtifactResponse {
  DeleteArtifactResponse(
    /// The deleted artifact's service ID.
    id: Int,
  )
}

/// The result of listing artifacts.
pub type ListArtifactsResponse {
  ListArtifactsResponse(
    /// The artifacts returned by the service.
    artifacts: List(Artifact),
  )
}
