// Narrowly scoped database types matching migrations 20261212000200 and 20261212000400
// for the passenger document validation and admin signed-URL Edge Functions.

type VerificationStatus =
  | "unverified"
  | "pending"
  | "under_review"
  | "approved"
  | "rejected"
  | "suspended";

export type PassengerEdgeDatabase = {
  public: {
    Tables: {
      identity_verifications: {
        Row: {
          id: string;
          user_id: string;
          target_role: "passenger" | "driver";
          status: VerificationStatus;
        };
        Insert: { [_ in never]: never };
        Update: { [_ in never]: never };
        Relationships: [];
      };
      passenger_documents: {
        Row: {
          id: string;
          passenger_id: string;
          verification_id: string;
          document_type: string;
          storage_bucket: string;
          storage_path: string;
          mime_type: string;
          byte_size: number;
          status: VerificationStatus;
        };
        Insert: { [_ in never]: never };
        Update: { [_ in never]: never };
        Relationships: [];
      };
    };
    Views: { [_ in never]: never };
    Functions: {
      record_passenger_document_access: {
        Args: { p_document_id: string };
        Returns: unknown;
      };
      attach_passenger_document: {
        Args: {
          p_verification_id: string;
          p_document_type: string;
          p_storage_path: string;
          p_mime_type: string;
          p_byte_size: number;
        };
        Returns: string;
      };
      reserve_passenger_document_validation: {
        Args: {
          p_passenger_id: string;
          p_verification_id: string;
          p_document_type: string;
          p_storage_path: string;
        };
        Returns: undefined;
      };
      record_passenger_document_validation: {
        Args: {
          p_passenger_id: string;
          p_verification_id: string;
          p_document_type: string;
          p_storage_path: string;
          p_mime_type: string;
          p_byte_size: number;
          p_content_sha256: string;
        };
        Returns: undefined;
      };
      abort_passenger_document_validation: {
        Args: {
          p_passenger_id: string;
          p_verification_id: string;
          p_document_type: string;
          p_storage_path: string;
        };
        Returns: boolean;
      };
    };
    Enums: {
      verification_status: VerificationStatus;
      app_user_role: "passenger" | "driver";
    };
    CompositeTypes: { [_ in never]: never };
  };
};
