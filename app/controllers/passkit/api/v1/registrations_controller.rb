module Passkit
  module Api
    module V1
      class RegistrationsController < ActionController::API
        before_action :load_pass, only: %i[create destroy]
        before_action :load_device, only: %i[show]

        def create
          device = Passkit::Device.find_or_create_by!(identifier: params[:device_id]) do |d|
            d.push_token = push_token
          end
          registration = @pass.registrations.find_or_create_by!(device: device)
          Passkit.notify(:registered, [@pass.id], reason: "device") if registration.previously_new_record?
          render json: {}, status: :created
        end

        def show
          if @device_ids.empty?
            render json: {}, status: :not_found
            return
          end

          passes = fetch_registered_passes
          if passes.none?
            render json: {}, status: :no_content
          else
            render json: updatable_passes(passes)
          end
        end

        # The URL carries the device library identifier, not our row id: compared with
        # passkit_device_id it was cast to an integer ("3a8f..." -> 3, "a8f..." -> NULL),
        # so a removed pass kept its registration and the device stayed on its push list.
        def destroy
          deleted = @pass.registrations.where(passkit_device_id: device_rows.select(:id)).delete_all
          Passkit.notify(:unregistered, [@pass.id], reason: "device") if deleted.positive?
          render json: {}, status: :ok
        end

        private

        def load_pass
          auth_header = request.headers["Authorization"]
          unless auth_header.present?
            render json: {}, status: :unauthorized
            return
          end

          auth_type, token = auth_header.split(' ', 2)
          case auth_type
          when 'ApplePass'
            @pass = Pass.find_by(serial_number: params[:serial_number], authentication_token: token)
          when 'AndroidPass'
            # Implementar lógica de autenticación para Android si es necesario
          else
            render json: {}, status: :unauthorized
            return
          end

          render json: {}, status: :unauthorized unless @pass
        end

        # A device that registers several passes at once can end up in more than one row
        # with the same identifier (find_or_create_by! races itself), each holding some of
        # its passes: every row counts as that device.
        def device_rows
          Passkit::Device.where(identifier: params[:device_id])
        end

        def load_device
          @device_ids = device_rows.ids
        end

        def fetch_registered_passes
          passes = Pass.where(id: Registration.where(passkit_device_id: @device_ids).select(:passkit_pass_id))
          passes = passes.where(passkit_passes: {pass_type_identifier: pass_type_identifiers}) if Pass.column_names.include?("pass_type_identifier")
          if params[:passesUpdatedSince].present?
            passes = passes.where('passkit_passes.updated_at > ?', Time.zone.parse(params[:passesUpdatedSince]))
          end
          passes
        end

        # A device asks per identifier. Passes created before the column existed have no
        # value and carry the default identifier.
        def pass_type_identifiers
          identifiers = [params[:pass_type_id]]
          identifiers << nil if params[:pass_type_id] == Passkit.configuration.pass_type_identifier
          identifiers
        end

        # The tag comes back as passesUpdatedSince and is compared with `>`: truncated to
        # seconds, a pass updated at 12:00:00.6 was newer than its own tag (12:00:00) and was
        # listed again on every check, so the device re-downloaded an unchanged pass and
        # logged "lastUpdated tag remained the same". Apple treats the tag as opaque.
        def updatable_passes(passes)
          {
            lastUpdated: passes.maximum('passkit_passes.updated_at').iso8601(6),
            serialNumbers: passes.pluck(:serial_number)
          }
        end

        def push_token
          return unless request&.body

          request.body.rewind
          JSON.parse(request.body.read)["pushToken"]
        end
      end
    end
  end
end