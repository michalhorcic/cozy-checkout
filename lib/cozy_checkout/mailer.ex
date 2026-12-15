defmodule CozyCheckout.Mailer do
  use Swoosh.Mailer, otp_app: :cozy_checkout

  def smtp? do
    Application.get_env(:cozy_checkout, __MODULE__, [])[:adapter] == CozyCheckout.Mail.SMTPAdapter
  end
end
