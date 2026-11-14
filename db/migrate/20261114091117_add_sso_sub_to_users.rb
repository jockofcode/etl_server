class AddSsoSubToUsers < ActiveRecord::Migration[8.0]
  def change
    # The sso server's stable user id ("sub" claim), set the first time a
    # user signs in through sso and their account is linked. SQLite has no
    # concurrent index builds; the users table is tiny.
    add_column :users, :sso_sub, :string
    add_index  :users, :sso_sub, unique: true
  end
end
